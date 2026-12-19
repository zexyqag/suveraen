{
  config,
  lib,
  pkgs,
  utils,
  ...
}:
let
  cfg = config.suveraen.cluster;
  source = config.suveraen.source;
  inherit (config.networking) hostName;
  snapshots = cfg.etcdSnapshots;
  snapshotDir = "/var/lib/rancher/k3s/server/db/snapshots";

  # Flux's install grants create rights on its own kinds to the built-in admin and edit roles, while its
  # controllers apply with cluster-admin rights; anyone with admin or edit in a namespace could then take over the
  # cluster. Drop those grants, and lock the controllers down so that a Flux object only gets the rights of the
  # service account it names, with no references into other namespaces or to remote bases; helm-controller alone may
  # read a chart from flux-system, which kubernetes/platform/policies/app/release-sources.yaml holds to the charts the
  # release ships.
  # A tenant's Kustomization can start on a new revision before the root one, cluster, gives it the release's
  # settings. Those then cut short that run's health checks, which would otherwise hold them back for up to its
  # timeout.
  # A Kustomization holds one of kustomize-controller's workers for as long as it waits on its objects' health, up to
  # its timeout, and a HelmRelease one of helm-controller's while Helm waits; with Flux's four of each, a few slow
  # ones, Ceph or a tenant waiting on its apps, held all the rest back for minutes. There is room for many at once
  # now, and a piece starts within seconds of what it depends on, not up to half a minute later.
  # The controllers, cluster admins all, run the digest the release pins for each image's tag, never what the tag
  # points at by then; `nix run .#flux-images` keeps the table and checks each new digest's signature.
  # Its network policies let its pods reach anything and any pod their metrics and webhooks; the server's take their
  # place in the same manifest, so that k3s puts in the one as it prunes the other.
  fluxImages = ./flux-images.json;
  fluxImage = ''select(.kind == "Deployment") | .. | select(tag == "!!map" and has("image")) | .image'';
  fluxComponents = pkgs.runCommand "flux-components.yaml" { } ''
    ${lib.getExe pkgs.fluxcd} install --export > install.yaml
    ${lib.getExe pkgs.yq-go} ea -o=json '[${fluxImage}]' install.yaml | ${lib.getExe pkgs.jq} --slurpfile pins ${fluxImages} '
      unique as $images | ($pins[0] | keys) as $pinned
      | [($images - $pinned)[] | "Flux runs \(.), which nixos/flux-images.json has no pin for."]
        + [($pinned - $images)[] | "nixos/flux-images.json pins \(.), which Flux does not run."]
      | if . == [] then empty else "\(join("\n"))\nnix run .#flux-images updates the table.\n" | halt_error end
    '
    ${lib.getExe pkgs.yq-go} '
      (select(.kind == "ClusterRole").metadata.labels) |=
        with_entries(select(.key | test("^rbac.authorization.k8s.io/aggregate-to-") | not))
      | (select(.kind == "Deployment" and .metadata.name == "kustomize-controller").spec.template.spec.containers[0].args) +=
        ["--no-cross-namespace-refs=true", "--no-remote-bases=true", "--default-service-account=default",
         "--feature-gates=CancelHealthCheckOnNewRevision=true", "--concurrent=20", "--requeue-dependency=5s"]
      | (select(.kind == "Deployment" and .metadata.name == "helm-controller").spec.template.spec.containers[0].args) +=
        ["--default-service-account=default", "--concurrent=8", "--requeue-dependency=5s",
         "--graceful-shutdown-timeout=${toString (platformShutdown / 2)}s"]
      | (select(.kind == "Deployment" and .metadata.name == "notification-controller").spec.template.spec.containers[0].args) +=
        ["--no-cross-namespace-refs=true"]
      | (select(.kind == "Deployment").spec.template.spec.priorityClassName) = "platform"
      | (${fluxImage}) |= . + "@" + load("${fluxImages}")[.]
      | select(.kind != "NetworkPolicy")
    ' install.yaml > $out
    cat ${fluxPolicies} >> $out
  '';

  # Every pod must meet the "restricted" Pod Security Standard unless the platform labels its namespace otherwise;
  # namespace admins can't change namespace labels. kube-system holds k3s's own pods.
  admissionConfig = pkgs.writeText "admission.json" (
    builtins.toJSON {
      apiVersion = "apiserver.config.k8s.io/v1";
      kind = "AdmissionConfiguration";
      plugins = [
        {
          name = "PodSecurity";
          configuration = {
            apiVersion = "pod-security.admission.config.k8s.io/v1";
            kind = "PodSecurityConfiguration";
            defaults = {
              enforce = "restricted";
              enforce-version = "latest";
              # Also flags Deployments and the like whose pods would be refused.
              warn = "restricted";
              warn-version = "latest";
            };
            exemptions.namespaces = [ "kube-system" ];
          };
        }
      ];
    }
  );

  # The priority classes' values (manifests below). Kubernetes' own, system-cluster-critical and system-node-critical,
  # start at 2000000000.
  priorities = {
    tenant = 1000;
    platform = 100000;
    system = 2000000000;
  };

  # On a shutdown the kubelet stops pods a group at a time, from the lowest priority up, each group for at most its
  # seconds: tenants', which hold the volumes, with room for PostgreSQL to shut down (kubernetes/apps/postgres); the
  # platform's, which a pod holds until no volume is mapped (kubernetes/platform/ceph); then Kubernetes' own and Ceph's
  # with its CSI node plugin, which the unmaps need. A group's seconds cover both its pods' stop and their volumes'
  # unmount, so helm-controller, which would wait up to ten minutes after a SIGTERM for work that ignores it, gives up
  # at half the platform's.
  platformShutdown = 60;
  shutdownGroups = [
    {
      priority = priorities.tenant;
      shutdownGracePeriodSeconds = 120;
    }
    {
      priority = priorities.platform;
      shutdownGracePeriodSeconds = platformShutdown;
    }
    {
      priority = priorities.system;
      shutdownGracePeriodSeconds = 60;
    }
  ];

  inherit (cfg) podCIDRs serviceCIDRs;

  # Named after its keys, so a changed list replaces the Secret instead of leaving removed keys in it.
  signersSecret = "release-signers-${
    builtins.substring 0 12 (builtins.hashString "sha256" (builtins.toJSON source.keys))
  }";

  inherit (cfg.nodeServices) resolver;
  apiPort = 6443;
  kubeletPort = 10250;
  v4 = lib.filter (cidr: !lib.hasInfix ":" cidr);
  v6 = lib.filter (lib.hasInfix ":");
  set = cidrs: "{ ${lib.concatStringsSep ", " cidrs} }";

  # The repository's URL as its scheme and authority, and the port source-controller fetches it at.
  repository = builtins.match "([A-Za-z][A-Za-z0-9+.-]*)://([^/?#]*).*" (toString source.repository);
  schemePorts = {
    http = 80;
    https = 443;
  };
  repositoryPort =
    let
      explicit = builtins.match ".*:([0-9]+)" (lib.last (lib.splitString "@" (lib.elemAt repository 1)));
    in
    if explicit != null then lib.toInt (lib.head explicit) else schemePorts.${lib.toLower (lib.head repository)};

  networkPolicy = namespace: name: spec: {
    apiVersion = "networking.k8s.io/v1";
    kind = "NetworkPolicy";
    metadata = { inherit name namespace; };
    inherit spec;
  };
  fluxPolicy = networkPolicy "flux-system";
  systemPolicy = networkPolicy "kube-system";

  # The labels k3s gives CoreDNS, the cluster's DNS.
  clusterDNS.k8s-app = "kube-dns";
  dnsPorts = [
    {
      protocol = "UDP";
      port = 53;
    }
    {
      protocol = "TCP";
      port = 53;
    }
  ];
  # This server's own addresses at the API server's port. Policies add up, so each server opens its own, under a name
  # of its own: a pod's policies hold its way to the API server on its own node too.
  apiServer = {
    to = map (address: {
      ipBlock.cidr = "${address}/${if lib.hasInfix ":" address then "128" else "32"}";
    }) cfg.nodeIP;
    ports = [
      {
        protocol = "TCP";
        port = apiPort;
      }
    ];
  };

  # Flux's pods reach one another, the cluster's DNS and the API server, and source-controller also the repository's
  # port anywhere but the cluster's pods and Services and link-local addresses; nothing but one another and the node
  # reaches them, as nothing reads their metrics and no Receiver takes webhooks. The nodes' own addresses stay in: the
  # release's cluster settings hold the nodes (NODE_CIDR), a server knows only its own, and these are the same on every
  # server.
  fluxPolicies = pkgs.writeText "flux-policies.yaml" (
    lib.concatMapStrings (policy: "---\n${builtins.toJSON policy}\n") [
      (fluxPolicy "default-deny" {
        podSelector = { };
        policyTypes = [
          "Ingress"
          "Egress"
        ];
      })
      (fluxPolicy "same-namespace" {
        podSelector = { };
        policyTypes = [
          "Ingress"
          "Egress"
        ];
        ingress = [ { from = [ { podSelector = { }; } ]; } ];
        egress = [ { to = [ { podSelector = { }; } ]; } ];
      })
      (fluxPolicy "dns" {
        podSelector = { };
        policyTypes = [ "Egress" ];
        egress = [
          {
            to = [
              {
                namespaceSelector.matchLabels."kubernetes.io/metadata.name" = "kube-system";
                podSelector.matchLabels = clusterDNS;
              }
            ];
            ports = dnsPorts;
          }
        ];
      })
      (fluxPolicy "repository" {
        podSelector.matchLabels.app = "source-controller";
        policyTypes = [ "Egress" ];
        egress = [
          {
            to = [
              {
                ipBlock = {
                  cidr = "0.0.0.0/0";
                  except = v4 (podCIDRs ++ serviceCIDRs) ++ [ "169.254.0.0/16" ];
                };
              }
              {
                ipBlock = {
                  cidr = "::/0";
                  except = v6 (podCIDRs ++ serviceCIDRs) ++ [ "fe80::/10" ];
                };
              }
            ];
            ports = [
              {
                protocol = "TCP";
                port = repositoryPort;
              }
            ];
          }
        ];
      })
    ]
  );

  # k3s may say it has started before its runtime answers.
  crictl = pkgs.writeShellApplication {
    name = "crictl";
    text = ''
      runtime=(${lib.getExe' pkgs.cri-tools "crictl"} --runtime-endpoint unix:///run/k3s/containerd/containerd.sock --timeout 20s)
      tries=6
      until "''${runtime[@]}" version >/dev/null; do
        tries=$((tries - 1))
        [ "$tries" -gt 0 ] || exit 1
        sleep 5
      done
      exec "''${runtime[@]}" "$@"
    '';
  };

  inherit (config.suveraen) metrics;
  # What the kubelet tells of the volumes pods have mounted.
  volumes = [
    "kubelet_volume_stats_available_bytes"
    "kubelet_volume_stats_capacity_bytes"
    "kubelet_volume_stats_inodes_free"
    "kubelet_volume_stats_inodes"
  ];
  # The kubelet's count of the pulls that failed, which it gives once one has.
  pullErrors = "kubelet_runtime_operations_errors_total";
  pulls = ''${pullErrors}{operation_type="pull_image"}'';
  # Which namespaces are a tenant's, and where its ID and its app are in their names, as the tenant-namespaces policy
  # tells, which admits no other.
  tenancy =
    let
      name = "object\\.metadata\\.name";
    in
    builtins.match ".*${name}\\.matches\\('\\^([^']+)'\\) \\?[[:space:]]+variables\\.tenant == ${name}\\.substring\\(0, ([0-9]+)\\).*${name}\\.substring\\(([0-9]+)\\).*" (
      builtins.readFile ../kubernetes/platform/policies/app/tenant-namespaces.yaml
    );
  # What the kubelet's series name beyond a pod and its container, cgroups, images and the runtime's and the machine's
  # own IDs, goes; a tenant's namespace gets its tenant's ID and its app.
  kubeletLabels = [
    {
      action = "labeldrop";
      regex = "id|image|name|uid|boot_id|machine_id|system_uuid";
    }
  ]
  ++ lib.optionals (tenancy != null) (
    let
      named = label: regex: {
        "if" = ''{namespace=~"${lib.elemAt tenancy 0}.*"}'';
        action = "replace";
        source_labels = [ "namespace" ];
        inherit regex;
        target_label = label;
      };
    in
    [
      (named "tenant" "(.{${lib.elemAt tenancy 1}}).*")
      (named "app" ".{${lib.elemAt tenancy 2}}(.*)")
    ]
  );

  inherit (cfg) edge stun;
  webPorts = lib.attrValues cfg.webPorts;
  edgePorts = lib.concatStringsSep ", " (
    map (port: "tcp . ${toString port}") webPorts
    ++ lib.optional (stun.port != null) "udp . ${toString stun.port}"
  );
  limit = "limit rate over ${toString edge.rate}/second burst ${toString edge.burst} packets";

  # Blocks live in the firewall's sets alone, so they end with their timeout, a reboot or a reload of the firewall.
  block = pkgs.writeShellApplication {
    name = "suveraen-block";
    runtimeInputs = [ pkgs.nftables ];
    text = ''
      usage() {
        echo "usage: suveraen-block ADDRESS[/LENGTH] DURATION" >&2
        echo "       suveraen-block --remove ADDRESS[/LENGTH]" >&2
        echo "DURATION is in minutes, hours or days (30m, 12h, 3d), at most ${toString edge.maxBlockHours}h." >&2
        exit 2
      }
      if [ $# != 2 ]; then
        usage
      elif [ "$1" = --remove ]; then
        target=$2 duration=
      else
        target=$1 duration=$2
      fi
      address=''${target%%/*}
      # Checked here, so that nft never takes a name to look up.
      if [[ $address =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]]; then
        set=blocked4 longest=32
      elif [[ $address =~ ^[0-9a-fA-F:]*:[0-9a-fA-F:]*$ ]]; then
        # The firewall counts an IPv6 client by its /64, which is what one client is given.
        set=blocked6 longest=64
      else
        usage
      fi
      length=$longest
      if [[ $target == */* ]]; then
        length=''${target#*/}
        if ! [[ $length =~ ^[1-9][0-9]?$ ]] || [ "$length" -gt "$longest" ]; then
          echo "suveraen-block: the prefix length must be 1 to $longest." >&2
          exit 2
        fi
      fi
      element="$address/$length"
      if [ -z "$duration" ]; then
        exec nft "delete element inet edge $set { $element }"
      fi
      if ! [[ $duration =~ ^([1-9][0-9]{0,5})([mhd])$ ]]; then
        usage
      fi
      n=''${BASH_REMATCH[1]}
      case ''${BASH_REMATCH[2]} in
        m) minutes=$n ;;
        h) minutes=$((n * 60)) ;;
        d) minutes=$((n * 1440)) ;;
      esac
      if [ "$minutes" -gt ${toString (edge.maxBlockHours * 60)} ]; then
        echo "suveraen-block: a block lasts at most ${toString edge.maxBlockHours}h." >&2
        exit 2
      fi
      # Added again, an element keeps the timeout it has, so it is replaced in the same transaction.
      exec nft "add element inet edge $set { $element }; delete element inet edge $set { $element };" \
        "add element inet edge $set { $element timeout ''${minutes}m }"
    '';
  };

  restore = pkgs.writeShellApplication {
    name = "suveraen-etcd-restore";
    runtimeInputs = [
      config.systemd.package
      pkgs.coreutils
      pkgs.unzip
      pkgs.gnugrep
      pkgs.gnutar
      pkgs.findutils
    ];
    text = ''
      token_file=${lib.escapeShellArg cfg.tokenFile}
      if [ $# = 2 ] && [ "$1" = --token-file ]; then
        token_file=$2
      elif [ $# != 0 ] || [ -t 0 ]; then
        echo "usage: suveraen-etcd-restore [--token-file FILE] < snapshot.zip" >&2
        exit 2
      fi
      token=$(<"$token_file")

      server=/var/lib/rancher/k3s/server
      db=$server/db
      # Not in the snapshots directory, whose files k3s lists as snapshots.
      work=$db/restore
      rm -rf "$work"
      install -d -m 0700 "$work"
      trap 'rm -rf "$work"' EXIT
      cat >"$work/snapshot.zip"
      unzip -tq "$work/snapshot.zip"
      # k3s 1.36.4 joins its snapshot directory with the path of a zip it is given, so it only unpacks zips named
      # from inside that directory.
      unzip -p "$work/snapshot.zip" >"$work/snapshot"

      systemctl stop k3s
      # A failed restore leaves the server as it found it. Before a token the snapshot wasn't made with shows, k3s has
      # written the server's credentials with that token, which a later start would refuse as newer than the
      # cluster's, and moved the database to etcd-old-<seconds> to put the snapshot in its place.
      tar -C "$server" --exclude=./db -cf "$work/server.tar" .
      started=$(date +%s)
      flagged=$([ -e "$db/reset-flag" ] && echo 1 || true)
      # k3s as its unit starts it, restoring the snapshot instead. A restore checks for the token before it reads
      # --token-file, so the token also goes in K3S_TOKEN.
      K3S_TOKEN=$token ${
        lib.replaceStrings [ "--token-file ${cfg.tokenFile}" ] [ ''--token-file "$token_file"'' ]
          config.systemd.services.k3s.serviceConfig.ExecStart
      } \
        --cluster-reset --cluster-reset-restore-path="$work/snapshot" 2>&1 | tee "$work/k3s.log" || true
      if ! grep -q "membership has been reset" "$work/k3s.log"; then
        for old in "$db"/etcd-old-*; do
          if [ -d "$old" ] && [ "''${old##*-}" -ge "$started" ]; then
            rm -rf "$db/etcd"
            mv "$old" "$db/etcd"
          fi
        done
        [ -n "$flagged" ] || rm -f "$db/reset-flag"
        find "$server" -mindepth 1 -maxdepth 1 ! -name db -exec rm -rf {} +
        tar -C "$server" -xpf "$work/server.tar"
        echo "The snapshot wasn't restored; the server is as it was, and k3s stays stopped." >&2
        exit 1
      fi
      systemctl start k3s
      echo "Restored. On each other server: stop k3s, move /var/lib/rancher/k3s/server/db/etcd aside, start k3s."
    '';
  };
in
{
  options.suveraen.cluster = {
    enable = lib.mkEnableOption "a k3s server with Flux";

    path = lib.mkOption {
      type = lib.types.str;
      example = "./kubernetes/clusters/example";
      description = "Directory in suveraen.source.repository that describes this cluster.";
    };

    nodeIP = lib.mkOption {
      type = lib.types.nonEmptyListOf lib.types.str;
      example = [
        "203.0.113.10"
        "2001:db8::1"
      ];
      description = "This node's IPv4 and IPv6 address; the cluster is dual-stack.";
    };

    tokenFile = lib.mkOption {
      type = lib.types.str;
      example = "/run/secrets/k3s-token";
      description = ''
        File holding the cluster's server token, a random password (`openssl rand -hex 32`). Every etcd snapshot
        carries the cluster's CA keys and secrets key encrypted with it, so a snapshot restores only with this token
        (`suveraen-etcd-restore [--token-file FILE] < snapshot.zip`): keep a copy off the machine and apart from the
        snapshots. Change it only through `k3s token rotate`, and keep the old token for as long as snapshots made with
        it are kept.
      '';
    };

    etcdSnapshots = {
      everyHours = lib.mkOption {
        type = lib.types.ints.between 1 24;
        default = 6;
        description = ''
          How often k3s snapshots etcd, in hours. It divides 24: the schedule starts over at midnight, so the snapshots
          stay evenly spaced.
        '';
      };

      keep = lib.mkOption {
        type = lib.types.ints.positive;
        default = 8;
        description = ''
          How many snapshots k3s keeps. That many compressed snapshots must fit rpool/etcd's reservation beside the
          database.
        '';
      };
    };

    edge = {
      rate = lib.mkOption {
        type = lib.types.ints.positive;
        default = 50;
        description = ''
          New connections to the web ports and STUN requests that one address, or one IPv6 /64, may make a second,
          counted together. The firewall counts them in memory alone, and forgets an address a minute after its last.
        '';
      };

      burst = lib.mkOption {
        type = lib.types.ints.positive;
        default = 200;
        description = "New connections and STUN requests one address may make at once before its rate applies.";
      };

      maxBlockHours = lib.mkOption {
        type = lib.types.ints.positive;
        default = 72;
        description = ''
          The longest `suveraen-block ADDRESS[/LENGTH] DURATION` keeps an address or prefix from the web ports and
          STUN.
        '';
      };
    };

    stun.port = lib.mkOption {
      type = lib.types.nullOr lib.types.port;
      default = null;
      example = 3478;
      description = ''
        The UDP port on which the node's addresses answer STUN binding requests, which tell a client the address and
        port it is seen from, so that devices behind NAT can connect to each other directly; or none. They answer
        nothing else, no TURN and nothing over TCP or TLS, and log no client's address. The host checks alert when one
        goes unanswered.
      '';
    };

    sopsAgeKeyFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "File holding the age key Flux decrypts the repository's secrets with.";
    };

    podCIDRs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      readOnly = true;
      internal = true;
      default = [
        "10.42.0.0/16"
        "fd42::/56"
      ];
      description = "The pods' address ranges, fixed when the cluster is created.";
    };

    serviceCIDRs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      readOnly = true;
      internal = true;
      default = [
        "10.43.0.0/16"
        "fd43::/112"
      ];
      description = "The Services' address ranges, fixed when the cluster is created.";
    };

    fluxRoot = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      readOnly = true;
      internal = true;
      default = {
        name = "cluster";
        namespace = "flux-system";
      };
      description = "The name and namespace of the Kustomization that applies the release's cluster directory.";
    };

    webPorts = lib.mkOption {
      type = lib.types.attrsOf lib.types.port;
      readOnly = true;
      internal = true;
      default = {
        http = 80;
        https = 443;
      };
      description = "The ports at which the gateway takes the web on the node's addresses: HTTP, which it only redirects, and HTTPS.";
    };

    gatewayCA = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "/var/lib/test-ca.pem";
      description = ''
        The CA the certificates the gateway's hosts serve come from, as the server's own clients of them trust it, for
        a test CA; null for the system's CAs.
      '';
    };

    crictl = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      internal = true;
      default = crictl;
      description = ''
        crictl, asking this host's container runtime, each command within 20 seconds once the runtime answers, for which
        it waits at most six tries of 20 seconds, 5 apart.
      '';
    };

    nodeServices = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      readOnly = true;
      internal = true;
      default = {
        resolver = "169.254.53.53";
        dnsUpdates = "169.254.53.54";
      };
      description = ''
        Link-local addresses, the same on every node, at which pods reach the node's own resolver and, on the DNS
        signer, the Knot that takes certificate challenges (dns.nix).
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = source.repository != null;
        message = "suveraen.cluster needs suveraen.source.repository for Flux to follow.";
      }
      {
        assertion = lib.mod 24 snapshots.everyHours == 0;
        message = "suveraen.cluster.etcdSnapshots.everyHours must divide 24.";
      }
      {
        assertion = lib.length (lib.attrNames config.suveraen.offsite.targets) >= 2;
        message = "suveraen.cluster needs two suveraen.offsite.targets, at independent providers: the cluster's state goes to both.";
      }
      {
        assertion = !metrics.enable || tenancy != null;
        message = "kubernetes/platform/policies/app/tenant-namespaces.yaml no longer tells a tenant's namespaces as cluster.nix reads it for the metrics.";
      }
      {
        assertion = source.repository == null || repository != null && schemePorts ? ${lib.toLower (lib.head repository)};
        message = "suveraen.source.repository must be an http:// or https:// URL, whose port alone Flux's pods may reach outside the cluster.";
      }
      {
        assertion = builtins.match "[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?" hostName != null;
        message = "networking.hostName must be a lowercase DNS label, as it names this server's own network policies for Flux's pods and CoreDNS.";
      }
    ];

    services.k3s = {
      enable = true;
      # k3s only supports upgrading one minor version at a time.
      package = pkgs.k3s_1_36;
      # Its own images, from its release's tarball, which nixpkgs pins by hash, rather than by tag from a registry.
      images = [ config.services.k3s.package.airgap-images ];
      role = "server";
      inherit (cfg) tokenFile;
      # Embedded etcd from the start, so more servers can join later.
      clusterInit = true;
      nodeIP = lib.concatStringsSep "," cfg.nodeIP;
      # Ingress is managed through Flux like everything else, and volumes come from Ceph, which keeps three copies.
      # The metrics server is the one pod that reads the kubelet, and nothing reads what it serves, no autoscaler and
      # no `kubectl top`; the server's own metrics read the kubelet on loopback.
      disable = [
        "traefik"
        "local-storage"
        "metrics-server"
      ];
      extraFlags = [
        # These must match on every server and can't change once the cluster exists.
        "--secrets-encryption"
        # XSalsa20-Poly1305; Kubernetes advises against the default, AES-CBC.
        "--secrets-encryption-provider=secretbox"
        "--flannel-backend=wireguard-native"
        "--flannel-ipv6-masq"
        "--cluster-cidr=${lib.concatStringsSep "," podCIDRs}"
        "--service-cidr=${lib.concatStringsSep "," serviceCIDRs}"

        # NodePorts are forwarded before the host firewall sees them; keep them off public addresses.
        "--kube-proxy-arg=nodeport-addresses=127.0.0.0/8,::1/128"
        # So would a Service's external IPs, for any address it names.
        "--kube-apiserver-arg=enable-admission-plugins+=DenyServiceExternalIPs"
        "--kube-apiserver-arg=admission-control-config-file=${admissionConfig}"
        # Without it k3s gives pods 8.8.8.8 when the host's resolver is on loopback.
        "--resolv-conf=${pkgs.writeText "resolv.conf" "nameserver ${resolver}\n"}"
        # Flux deploys everything; k3s's own chart installer would be one more way to cluster-wide rights.
        "--disable-helm-controller"

        # Snapshots of etcd, which suveraen-etcd-restore restores. The module puts flags into ExecStart as they are,
        # so the schedule's spaces are quoted for systemd.
        (utils.escapeSystemdExecArg "--etcd-snapshot-schedule-cron=0 */${toString snapshots.everyHours} * * *")
        "--etcd-snapshot-retention=${toString snapshots.keep}"
        "--etcd-snapshot-compress"

        # A controller that can't renew its lease in time ends k3s, and the API server and kubelet with it. The
        # upstream ones k3s runs allow 10s, which etcd can take while every pod starts after a boot; k3s's own
        # controllers allow 30s.
        "--kube-controller-manager-arg=leader-elect-lease-duration=45s"
        "--kube-controller-manager-arg=leader-elect-renew-deadline=30s"
        "--kube-scheduler-arg=leader-elect-lease-duration=45s"
        "--kube-scheduler-arg=leader-elect-renew-deadline=30s"
        "--kube-cloud-controller-manager-arg=leader-elect-lease-duration=45s"
        "--kube-cloud-controller-manager-arg=leader-elect-renew-deadline=30s"
      ];
      extraKubeletConfig = {
        # A fork bomb in one pod can't use up the node's process IDs.
        podPidsLimit = 4096;
        # Pods that don't name a seccomp profile get the runtime's default filter.
        seccompDefault = true;
        shutdownGracePeriodByPodPriority = shutdownGroups;
        # k3s starts its network policy controller, which no pod is held to any policy before, once the node reports
        # itself Ready after that controller's own start; an unchanged status is otherwise reported every 5 minutes.
        nodeStatusReportFrequency = "10s";
      };
      manifests = {
        # When the nodes run short, the platform's pods (priorityClassName platform) are scheduled ahead of tenants',
        # which get the default and may be evicted to make room.
        priority-classes.content = [
          {
            apiVersion = "scheduling.k8s.io/v1";
            kind = "PriorityClass";
            metadata.name = "platform";
            value = priorities.platform;
            description = "The platform every tenant relies on.";
          }
          {
            apiVersion = "scheduling.k8s.io/v1";
            kind = "PriorityClass";
            metadata.name = "tenant";
            value = priorities.tenant;
            globalDefault = true;
            description = "Tenants' apps.";
          }
        ];
        flux-components.source = fluxComponents;
        flux-source.content = {
          apiVersion = "source.toolkit.fluxcd.io/v1";
          kind = "GitRepository";
          metadata = {
            name = "suveraen";
            namespace = "flux-system";
          };
          spec = {
            interval = "5m";
            url = source.repository;
            ref.branch = source.branch;
          }
          # Flux keeps the last verified commit when the head isn't signed by a signer.
          // lib.optionalAttrs (source.signers != [ ]) {
            verify = {
              mode = "HEAD";
              secretRef.name = signersSecret;
            };
          };
        };
        flux-signers = lib.mkIf (source.signers != [ ]) {
          content = {
            apiVersion = "v1";
            kind = "Secret";
            metadata = {
              name = signersSecret;
              namespace = "flux-system";
            };
            # Public keys, so the world-readable store is fine. Flux wants just "type key" per entry.
            stringData = lib.listToAttrs (
              lib.imap0 (i: k: lib.nameValuePair "signer-${toString i}.sshpub" "${k.type} ${k.key}") source.keys
            );
          };
        };
        flux-sync.content = {
          apiVersion = "kustomize.toolkit.fluxcd.io/v1";
          kind = "Kustomization";
          metadata = cfg.fluxRoot;
          spec = {
            interval = "10m";
            sourceRef = {
              kind = "GitRepository";
              name = "suveraen";
            };
            inherit (cfg) path;
            prune = true;
            # Flux applies the signed repository with its own cluster-wide account. The cluster directory gives every
            # Kustomization it lists the same; charts in an app's namespace get only that namespace's deployer account.
            serviceAccountName = "kustomize-controller";
          }
          // lib.optionalAttrs (cfg.sopsAgeKeyFile != null) {
            decryption = {
              provider = "sops";
              secretRef.name = "sops-age";
            };
          };
        };
        # k3s applies its manifests in the order of their names, so this one comes after flux-components, which makes
        # the namespace.
        "flux-node-${hostName}".content = fluxPolicy "api-server-${hostName}" {
          podSelector = { };
          policyTypes = [ "Egress" ];
          egress = [ apiServer ];
        };
        # k3s's own pods may reach out to what CoreDNS needs alone: the API server, and the node's resolver, which it
        # hands every name it doesn't answer itself. ServiceLB's pods need nothing: kube-proxy takes the packets for the
        # addresses they publish ahead of their host ports, and what they would hand on under the local traffic policy,
        # to the node's NodePort, finds nothing there, as NodePorts answer on loopback alone. The way in stays open, as
        # every pod asks CoreDNS.
        kube-system-policies.content = [
          (systemPolicy "default-deny-egress" {
            podSelector = { };
            policyTypes = [ "Egress" ];
          })
          (systemPolicy "coredns" {
            podSelector.matchLabels = clusterDNS;
            policyTypes = [ "Egress" ];
            egress = [
              {
                to = [ { ipBlock.cidr = "${resolver}/32"; } ];
                ports = dnsPorts;
              }
            ];
          })
        ];
        "kube-system-node-${hostName}".content = systemPolicy "coredns-api-server-${hostName}" {
          podSelector.matchLabels = clusterDNS;
          policyTypes = [ "Egress" ];
          egress = [ apiServer ];
        };
      };
    };
    # With this file k3s remembers what it imported, rather than unpacking the tarball again on every start.
    systemd.tmpfiles.rules = [ "f /var/lib/rancher/k3s/agent/images/.cache.json" ];

    # logind holds a poweroff back while the kubelet stops its groups, with time for its steps between them.
    services.logind.settings.Login.InhibitDelayMaxSec = lib.foldl' (
      sum: group: sum + group.shutdownGracePeriodSeconds
    ) 30 shutdownGroups;
    # A switch reloads logind with it at once (reloadIfChanged makes the trigger's restart a reload). The kubelet it
    # restarts would otherwise find the old limit and write its own, the bare sum, to /etc/systemd/logind.conf.d, where
    # it would stay.
    systemd.services.systemd-logind = {
      reloadIfChanged = true;
      restartTriggers = [ config.environment.etc."systemd/logind.conf".source ];
    };

    # An hour past when the next snapshot was due.
    suveraen.checks.files.etcd-snapshots = {
      path = snapshotDir;
      maxAge = "${toString (snapshots.everyHours + 1)}h";
    };
    suveraen.offsite.sources.etcd = {
      directory = snapshotDir;
      pattern = "*.zip";
      verify = "${lib.getExe pkgs.unzip} -tq";
      inherit (snapshots) keep everyHours;
    };

    # The server's metrics read the kubelet's with an account that may read its metrics and nothing else: neither the
    # kubelet's other paths (nodes/proxy, nodes/stats, nodes/log) nor any pod or Secret.
    services.k3s.manifests.metrics = lib.mkIf metrics.enable {
      content = [
        {
          apiVersion = "v1";
          kind = "ServiceAccount";
          metadata = {
            name = "metrics";
            namespace = "kube-system";
          };
        }
        {
          apiVersion = "rbac.authorization.k8s.io/v1";
          kind = "ClusterRole";
          metadata.name = "suveraen-metrics";
          rules = [
            {
              apiGroups = [ "" ];
              resources = [ "nodes/metrics" ];
              verbs = [ "get" ];
            }
          ];
        }
        {
          apiVersion = "rbac.authorization.k8s.io/v1";
          kind = "ClusterRoleBinding";
          metadata.name = "suveraen-metrics";
          roleRef = {
            apiGroup = "rbac.authorization.k8s.io";
            kind = "ClusterRole";
            name = "suveraen-metrics";
          };
          subjects = [
            {
              kind = "ServiceAccount";
              name = "metrics";
              namespace = "kube-system";
            }
          ];
        }
      ];
    };

    # What k3s serves of the kubelet's and etcd's metrics, on loopback: of the kubelet, its volumes' use and the pulls
    # that failed, and of its pods, as only sums per namespace, how much CPU they take and how long they stall on I/O;
    # etcd's size against its quota. Each is lost while k3s is, which the cluster's own finding tells of.
    suveraen.metrics = lib.mkIf metrics.enable {
      # What the kubelet's are read with: a token for the account above, valid for an hour, made again each time k3s
      # starts and every credentialInterval of the metrics', so one that ran out while the cluster couldn't be read is
      # soon replaced once it can; and the CA the kubelet's certificate is from. One that can't be had leaves the
      # kubelet's targets down, which stands while the cluster can't be read.
      credentials = {
        kubelet-token = {
          path = [ config.services.k3s.package ];
          after = [ "k3s.service" ];
          # Twelve tries, of up to half a minute each.
          timeout = 420;
          script = ''
            cache=$(mktemp -d)
            # The API server may take a while to serve the account once k3s is up.
            for _ in $(seq 12); do
              if token=$(kubectl --kubeconfig /etc/rancher/k3s/k3s.yaml --request-timeout=20s --cache-dir "$cache" \
                -n kube-system create token metrics --duration=1h); then
                printf '%s' "$token"
                exit 0
              fi
              sleep 10
            done
            exit 1
          '';
        };
        kubelet-ca = {
          after = [ "k3s.service" ];
          script = "cat /var/lib/rancher/k3s/server/tls/server-ca.crt";
        };
      };

      jobs =
        let
          kubelet = path: {
            scrape = {
              scheme = "https";
              metrics_path = path;
              static_configs = [ { targets = [ "127.0.0.1:${toString kubeletPort}" ]; } ];
              bearer_token_file = metrics.credentials.kubelet-token.file;
              # k3s signs the kubelet's certificate, for 127.0.0.1 too, with the server CA.
              tls_config.ca_file = metrics.credentials.kubelet-ca.file;
            };
            relabel = kubeletLabels;
            needsCluster = true;
          };
          # The per-pod series in, the namespace's out, keeping its tenant and app.
          perNamespace = input: output: {
            inherit input output;
            by = [
              "namespace"
              "tenant"
              "app"
            ];
          };
        in
        {
          kubelet = kubelet "/metrics" // {
            keep = volumes ++ [ pulls ];
            labels = [
              "namespace"
              "persistentvolumeclaim"
            ];
            # As many as the volumes pods have mounted, and the pulls' errors once a pull has failed.
            optional = volumes ++ [ pullErrors ];
          };
          cadvisor = kubelet "/metrics/cadvisor" // {
            keep = [
              # A pod's own cgroup, which unlike its containers' names no container, and unlike its sandbox's no image.
              ''container_pressure_io_stalled_seconds_total{container="", image="", namespace!=""}''
              "machine_cpu_cores"
            ];
            aggregate."namespace:container_pressure_io_stalled_seconds:rate_avg" =
              perNamespace "container_pressure_io_stalled_seconds_total" "rate_avg";
            labels = [ "namespace" ];
          };
          resource = kubelet "/metrics/resource" // {
            keep = [ "pod_cpu_usage_seconds_total" ];
            aggregate."namespace:pod_cpu_usage_seconds:rate_sum" =
              perNamespace "pod_cpu_usage_seconds_total" "rate_sum";
            labels = [ "namespace" ];
          };
          # k3s serves etcd's on loopback alone, without a credential.
          etcd = {
            scrape.static_configs = [ { targets = [ "127.0.0.1:2381" ]; } ];
            keep = [
              "etcd_mvcc_db_total_size_in_bytes"
              "etcd_server_quota_backend_bytes"
            ];
            needsCluster = true;
          };
          node.keep = [ "node_vmstat_oom_kill" ];
        };

      # The kubelet's metrics tell only of containers that run, which one that exits at once never is, nor one the
      # kernel killed for memory, whose own count goes with its cgroup; the runtime's records tell of each, of which
      # this keeps only the names the pod gives it, its latest attempt and whether it was last killed for memory. That
      # last comes from systemd, as the runtime's cgroups are its scopes: it reads a scope's count of kills before it
      # removes the cgroup, which the runtime may read only after, find gone, and then record the kill as an error.
      textfiles.containers = {
        path = [
          cfg.crictl
          pkgs.jq
          config.systemd.package
        ];
        needsCluster = true;
        after = [ "k3s.service" ];
        # Up to 145 seconds for the runtime to answer, and then what the writer asks it.
        timeout = 180;
        labels = [
          "namespace"
          "pod"
          "container"
        ];
        script = ''
          # Read whole first, so a runtime or a journal that can't be asked fails the writer, and its file goes stale.
          listed=$(crictl ps -a -o json)
          # The scopes in which systemd itself found the kernel killed for memory since boot
          # (SD_MESSAGE_UNIT_OUT_OF_MEMORY), each named after its container's ID.
          ids=$(journalctl -b -q -o json --output-fields=UNIT _PID=1 MESSAGE_ID=fe6faa94e7774663a0da52717891d8ef \
            | jq -r '.UNIT | strings | capture("^cri-containerd-(?<id>[0-9a-f]{64})\\.scope$").id')
          declare -A oomed=()
          for id in $ids; do oomed[$id]=1; done
          attempts=() killed=()
          while IFS=$'\t' read -r namespace pod container attempt exited; do
            labels="namespace=\"$namespace\",pod=\"$pod\",container=\"$container\""
            oom=0
            if [ -n "$exited" ] && [ -n "''${oomed[$exited]:-}" ]; then oom=1; fi
            attempts+=("container_attempt{$labels} $attempt")
            killed+=("container_oom_killed{$labels} $oom")
          done < <(jq -r '
            def named: type == "string" and test("^[a-z0-9]([-a-z0-9.]*[a-z0-9])?$");
            [.containers[] | {namespace: .labels["io.kubernetes.pod.namespace"], pod: .labels["io.kubernetes.pod.name"],
              container: .labels["io.kubernetes.container.name"], attempt: (.metadata.attempt // 0),
              exited: (.state == "CONTAINER_EXITED"), id}
             | select((.namespace | named) and (.pod | named) and (.container | named))]
            | group_by([.namespace, .pod, .container])[]
            | [.[0].namespace, .[0].pod, .[0].container, (map(.attempt) | max),
               (map(select(.exited)) | max_by(.attempt) | .id // "")]
            | @tsv' <<<"$listed")
          if [ "''${#attempts[@]}" -gt 0 ]; then
            printf '%s\n' '# TYPE container_attempt gauge' "''${attempts[@]}" '# TYPE container_oom_killed gauge' "''${killed[@]}"
          fi
        '';
        families = [
          "container_attempt"
          "container_oom_killed"
        ];
      };

      rules =
        let
          # A container the kernel killed for memory last, which started again or first showed so within the hour.
          oomed = "(container_oom_killed == 1 and on(namespace, pod, container) (increase(container_attempt[1h]) > 0 or changes(container_oom_killed[1h]) > 0))";
          kills = "(increase(node_vmstat_oom_kill[1h]) > 0)";
        in
        {
          # A crash loop of any cause, counting only the restarts seen within the hour, and the container's own while
          # it is there.
          "containers restarting" = {
            expr = "(increase(container_attempt[1h]) >= 3 and max_over_time(container_attempt[1h]) - min_over_time(container_attempt[1h]) >= 3) and container_attempt";
            title = "containers restarting";
            cleared = "containers no longer restarting";
            detail = "started {{ $value | humanize }} times again in the last hour";
            key = [
              "namespace"
              "pod"
              "container"
            ];
            reads = [ "container_attempt" ];
          };
          # Each kill of a container's is counted in the host's too, and found by the container killed while it is
          # there; any other by the host alone, but while a container's was found within the hour, which went with it.
          "OOM kills" = {
            # Looked for at every evaluation, as the container's record may be there for a few of them only.
            expr =
              "${kills} * on() group_right() ${oomed}"
              + " or (${kills} unless on() max_over_time(${oomed}[1h:${metrics.interval}]))";
            title = "OOM kills";
            cleared = "no more OOM kills";
            detail = "the kernel killed {{ $value | humanize }} for want of memory in the last hour";
            key = [
              "namespace"
              "pod"
              "container"
            ];
            reads = [
              "node_vmstat_oom_kill"
              "container_oom_killed"
              "container_attempt"
            ];
          };
          # A pod whose image can't be pulled never starts a container, so no rule on containers finds it.
          "image pulls failing" = {
            expr = "increase(${pulls}[1h]) >= 3";
            title = "image pulls failing";
            cleared = "image pulls no longer failing";
            detail = "{{ $value | humanize }} failed in the last hour";
            reads = [ pullErrors ];
          };
          # The kubelet tells only of volumes a pod on this node mounts: one that stays unmounted longer than holdFor,
          # as with its app scaled down, clears, and alerts again once mounted.
          "volumes nearly full" = {
            expr = "kubelet_volume_stats_available_bytes / kubelet_volume_stats_capacity_bytes < 0.1 or kubelet_volume_stats_inodes_free / kubelet_volume_stats_inodes < 0.1";
            title = "volumes nearly full";
            cleared = "volumes have room again";
            detail = "{{ $value | humanizePercentage }} of its space or inodes free";
            key = [
              "namespace"
              "persistentvolumeclaim"
            ];
            reads = volumes;
          };
          # Past its quota etcd takes no more writes, and the cluster no change.
          "etcd filling" = {
            expr = "etcd_mvcc_db_total_size_in_bytes / etcd_server_quota_backend_bytes > 0.8";
            priority = 5;
            title = "etcd filling";
            cleared = "etcd has room again";
            detail = "{{ $value | humanizePercentage }} of its quota taken";
            reads = [
              "etcd_mvcc_db_total_size_in_bytes"
              "etcd_server_quota_backend_bytes"
            ];
          };
          # No pod has a CPU limit, so one tenant can slow every other.
          "tenant busy" = {
            expr = ''namespace:pod_cpu_usage_seconds:rate_sum{tenant!=""} / on() group_left() max(machine_cpu_cores) > 0.25'';
            title = "tenant busy";
            cleared = "tenant no longer busy";
            detail = "its pods took {{ $value | humanizePercentage }} of the node's cores";
            key = [ "namespace" ];
            reads = [
              "namespace:pod_cpu_usage_seconds:rate_sum"
              "machine_cpu_cores"
            ];
          };
          "tenant stalled" = {
            expr = ''namespace:container_pressure_io_stalled_seconds:rate_avg{tenant!=""} > 0.2'';
            title = "tenant stalled";
            cleared = "tenant no longer stalled";
            detail = "its pods stalled on I/O {{ $value | humanizePercentage }} of the time, on average";
            key = [ "namespace" ];
            reads = [ "namespace:container_pressure_io_stalled_seconds:rate_avg" ];
          };
        };
    };
    # The kernel's count of OOM kills, which "OOM kills" reads.
    services.prometheus.exporters.node.enabledCollectors = lib.mkIf metrics.enable [ "vmstat" ];

    systemd.services.flux-sops-key = lib.mkIf (cfg.sopsAgeKeyFile != null) {
      description = "Give Flux the key to the repository's secrets";
      after = [ "k3s.service" ];
      wants = [ "k3s.service" ];
      wantedBy = [ "multi-user.target" ];
      path = [ config.services.k3s.package ];
      environment.KUBECONFIG = "/etc/rancher/k3s/k3s.yaml";
      serviceConfig = {
        Type = "oneshot";
        Restart = "on-failure";
        RestartSec = 10;
      };
      script = ''
        until kubectl get namespace flux-system >/dev/null 2>&1; do sleep 5; done
        kubectl -n flux-system create secret generic sops-age \
          --from-file=age.agekey=${lib.escapeShellArg cfg.sopsAgeKeyFile} \
          --dry-run=client -o yaml | kubectl apply -f -
      '';
    };

    systemd.network.netdevs."20-node-services".netdevConfig = {
      Kind = "dummy";
      Name = "node-services";
    };
    systemd.network.networks."20-node-services" = {
      matchConfig.Name = "node-services";
      address = map (a: "${a}/32") (lib.attrValues cfg.nodeServices);
      linkConfig.RequiredForOnline = "no";
    };
    services.unbound.settings.server = {
      interface = [ resolver ];
      # Host-network pods query from the resolver's own address.
      access-control = map (cidr: "${cidr} allow") (podCIDRs ++ [ "${resolver}/32" ]);
    };

    # Ceph's block devices map through the host kernel, and its OSDs open their disks with dm-crypt. The CSI plugin
    # can't load modules from NixOS's module path, so they are loaded at boot.
    boot.kernelModules = [
      "rbd"
      "dm_crypt"
    ];

    environment.systemPackages = [
      pkgs.kubectl
      restore
      block
    ];
    environment.variables.KUBECONFIG = "/etc/rancher/k3s/k3s.yaml";

    # Pods may reach the API server and the node's resolver on the host, and on the DNS signer its Knot (dns.nix);
    # nothing else there but what is open to every source.
    networking.firewall.extraInputRules = ''
      ip saddr ${set (v4 podCIDRs)} tcp dport ${toString apiPort} accept
      ip6 saddr ${set (v6 podCIDRs)} tcp dport ${toString apiPort} accept
      ip saddr ${set (v4 podCIDRs)} ip daddr ${resolver} meta l4proto { tcp, udp } th dport 53 accept
    '';
    networking.firewall.allowedTCPPorts = webPorts;
    networking.firewall.allowedUDPPorts = lib.optional (stun.port != null) stun.port;

    # The module's cli-ip and cli-port open nothing: coturn's CLI stays off without a password.
    services.coturn = lib.mkIf (stun.port != null) {
      enable = true;
      listening-port = stun.port;
      listening-ips = cfg.nodeIP;
      no-tcp = true;
      no-tls = true;
      no-dtls = true;
      extraConfig = ''
        stun-only
        log-file=stdout
      '';
    };

    # Just past kube-proxy's translation. A packet still bound for the Services' ranges here would take the default
    # route out of the uplink: one for a Service kube-proxy hasn't put in yet or a port none has, and one for a Service
    # without endpoints too, as kube-router accepts what a pod's policies allow ahead of kube-proxy's refusal. A packet
    # conntrack finds invalid isn't translated either, even within a translated connection: it is dropped, as
    # kube-proxy drops it, since a reset would end that connection.
    networking.nftables.tables.services =
      let
        services = ''
          ip daddr ${set (v4 serviceCIDRs)} jump refuse
          ip6 daddr ${set (v6 serviceCIDRs)} jump refuse
        '';
      in
      {
        family = "inet";
        content = ''
          chain refuse {
            ct state invalid drop
            meta l4proto tcp reject with tcp reset
            reject
          }
          chain prerouting {
            type filter hook prerouting priority dstnat + 1; policy accept;
            ${services}
          }
          chain output {
            type filter hook output priority dstnat + 1; policy accept;
            ${services}
          }
        '';
      };

    # kube-router accepts, whatever a pod's network policies say, every echo request it sends, which containerd lets
    # any pod's users send, and every neighbour solicitation and advertisement, which conntrack leaves untracked and a
    # pod that may send raw packets can address anywhere. Those for other pods, the node's own addresses and the link
    # go on, and those for the Services' ranges to the table above; the rest are refused at once, as policies refuse,
    # another server's addresses among them, as a server knows only its own.
    networking.nftables.tables.echo = {
      family = "inet";
      content = ''
        chain prerouting {
          type filter hook prerouting priority filter; policy accept;
          ip saddr ${set (v4 podCIDRs)} icmp type echo-request ip daddr != ${set (v4 (podCIDRs ++ serviceCIDRs))} fib daddr type != local reject with icmpx admin-prohibited
          ip6 saddr ${set (v6 podCIDRs)} icmpv6 type { echo-request, nd-neighbor-solicit, nd-neighbor-advert } ip6 daddr != ${set (v6 (podCIDRs ++ serviceCIDRs) ++ [ "fe80::/10" "ff00::/8" ])} fib daddr type != local reject with icmpx admin-prohibited
        }
      '';
    };

    # Ahead of kube-proxy's rules, while packets still carry the node's own address and port. Each STUN request is
    # counted, not a flow's first alone: each is answered, and a flood from one port is one flow.
    networking.nftables.tables.edge = {
      family = "inet";
      content = ''
        set blocked4 { type ipv4_addr; flags interval, timeout; }
        set blocked6 { type ipv6_addr; flags interval, timeout; }
        set new4 { type ipv4_addr; size 65536; flags dynamic, timeout; timeout 1m; }
        set new6 { type ipv6_addr; size 65536; flags dynamic, timeout; timeout 1m; }
        chain prerouting {
          type filter hook prerouting priority dstnat - 10; policy accept;
          meta l4proto != { tcp, udp } return
          fib daddr type != local return
          meta l4proto . th dport != { ${edgePorts} } return
          ip saddr @blocked4 drop
          ip6 saddr @blocked6 drop
          meta l4proto tcp ct state != new return
          update @new4 { ip saddr ${limit} } drop
          update @new6 { ip6 saddr & ffff:ffff:ffff:ffff:: ${limit} } drop
        }
      '';
    };
  };
}
