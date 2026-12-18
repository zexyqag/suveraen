# Boots a watcher and a server in VMs. The server comes up dual-stack, holding pods to network policies within a minute
# of being Ready, with Flux installed and pointed at the repository, out of reach of namespace admins and reading
# nothing but the release's one GitRepository and HelmCharts built from it in flux-system, pods held to the restricted
# Pod Security Standard, secrets encrypted at rest with
# secretbox and only SSH, web and STUN ports open. Ceph's disks have stable names, their DB volumes lie on an array over
# both system disks, the kernel maps and decrypts Ceph's volumes without loading modules, and k3s keeps no volumes of
# its own. An app's charts reach only its own namespace and can neither widen who may act there nor publish ports, no
# namespace but Ceph's leaves restricted Pod Security, pods outside kube-system run only images named by digest, and no
# Service takes external IPs. A tenant's namespaces, names in flux-system and hosts are its own, Gateways stay in the
# gateway namespace, and so do certificates and ACME
# orders unless an app terminates TLS for its one host itself, Issuers sign a namespace's own names only where
# the platform allows a private CA, a tenant's PostgreSQL takes no restore while it runs, and the platform's
# pods, and Ceph's, run at priorities no tenant's may ask for. Only the platform's backup jobs and movers, and an app's
# proxy to the hosts its template lists, reach out of a tenant's namespace, and its apps' charts can change neither what
# they run nor the keys their copies go with, nor make or delete a volume copied off-site. Hosts and pods resolve names
# through the node's own resolver, and clocks use NTS. The watcher's ntfy only takes known publishers and keeps its
# account API, stats and attachments closed; the server's alerts reach a phone account; Gatus raises an alert when the
# server's heartbeat stops, when its checks do and while its boot-time SSH port is open, and says when each ends; and
# the server falls back to a second channel when the watcher is gone, and says there when the watcher's ntfy stops
# answering; a daily publish the way its alerts go tells the watcher when that way is broken. The server and its Flux
# only take commits signed by a release signer, the server never goes back to an older one, and it alerts when its
# configuration, or the nixpkgs its release locks, gets old. The server keeps its metrics on loopback behind a password,
# and its daemons reach nothing else; they read the clock from chrony, and the kubelet with an account that may read its
# metrics alone, of whose pods they keep only sums per namespace. The server's checks read how old the backups the
# cluster records are, Ceph's health, Flux's objects, the certificates and the Gateways with an account that reads
# nothing else, ask the node's addresses for STUN, read what the rules on its metrics find, such as a failed unit, a
# dataset filling, a tenant's container that keeps restarting or one the kernel kills for memory, and alert once per
# change, also when the cluster or the rules can't be read. Its etcd snapshots reach both providers encrypted to
# recovery keys, under a prefix its key can neither leave nor empty; with one provider down they still reach the other,
# and the phone hears of it. Wiped, the server comes back from a provider's copy through its restore command, with its
# token file alone; another token leaves a running server's own database in place.
# Flux's controllers run the digests the release pins for their images' tags, which they can't pull here, out of reach
# of their registry, and the rules on the server's metrics find those pulls failing.
# What a pod or the host sends to the Services' ranges that kube-proxy doesn't translate is refused at once and goes
# nowhere.
# A pod's echo requests reach the node and other pods, and one to the watcher is refused at once and goes nowhere, as is
# a neighbour solicitation sent it from a pod, while the host still pings the watcher.
# Flux's namespace holds the server's network policies alone, under which its pods reach the cluster's DNS and, of
# the host, the API server alone; so does k3s's, under which CoreDNS reaches the API server and the node's resolver,
# and its other pods nothing. No network policy takes an egress rule that names no peer, in any namespace.
# A LoadBalancer Service with the local traffic policy, as the gateway's is, hands its pods each client's own address.
# One address, or one IPv6 /64, opens only so many web connections and sends only so many STUN requests a second, each
# counted, in memory alone; the operator can block one there for a while, and the firewall keeps no record of the
# connections it refuses.
# A poweroff waits, within logind's limit, while the kubelet stops pods by priority.
{ pkgs, module }:
let
  repository = "https://example.invalid/suveraen.git";
  path = "./kubernetes/clusters/test";
  adminKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIN9QsUU2i+9+MwdvtxOsPVD6L24UHYJXVJRI2oe+9oHP example";

  watching = import ./vm-watcher.nix pkgs;
  inherit (watching) secrets phone ops;

  # nixpkgs' well-known test keys: the ed25519 one signs releases, the other one isn't a signer.
  keys = import (pkgs.path + "/nixos/tests/ssh-keys.nix") pkgs;
  signer = keys.snakeOilEd25519PublicKey;

  # The tenant policies match these kinds by group and resource, and the servers' checks read their status; their real
  # definitions come with the platform, which this test doesn't deploy.
  standIns = pkgs.writeText "stand-in-crds.json" (
    builtins.toJSON {
      apiVersion = "v1";
      kind = "List";
      items =
        map
          (
            {
              group,
              kind,
              scope ? "Namespaced",
              version ? "v1",
            }:
            let
              singular = pkgs.lib.toLower kind;
            in
            {
              apiVersion = "apiextensions.k8s.io/v1";
              kind = "CustomResourceDefinition";
              metadata = {
                name = "${singular}s.${group}";
                # Required for groups under k8s.io.
                annotations."api-approved.kubernetes.io" = "unapproved, stand-in for a test";
              };
              spec = {
                inherit group scope;
                names = {
                  inherit kind singular;
                  plural = "${singular}s";
                };
                versions = [
                  {
                    name = version;
                    served = true;
                    storage = true;
                    schema.openAPIV3Schema = {
                      type = "object";
                      x-kubernetes-preserve-unknown-fields = true;
                    };
                  }
                ];
              };
            }
          )
          [
            {
              group = "gateway.networking.k8s.io";
              kind = "Gateway";
            }
            {
              group = "gateway.networking.k8s.io";
              kind = "ListenerSet";
            }
            {
              group = "gateway.networking.k8s.io";
              kind = "HTTPRoute";
            }
            {
              group = "gateway.networking.k8s.io";
              kind = "TLSRoute";
            }
            {
              group = "gateway.networking.k8s.io";
              kind = "ReferenceGrant";
            }
            {
              group = "cert-manager.io";
              kind = "Certificate";
            }
            {
              group = "cert-manager.io";
              kind = "CertificateRequest";
            }
            {
              group = "cert-manager.io";
              kind = "Issuer";
            }
            {
              group = "cert-manager.io";
              kind = "ClusterIssuer";
              scope = "Cluster";
            }
            {
              group = "acme.cert-manager.io";
              kind = "Order";
            }
            {
              group = "acme.cert-manager.io";
              kind = "Challenge";
            }
            {
              group = "postgresql.cnpg.io";
              kind = "Cluster";
            }
            {
              group = "barmancloud.cnpg.io";
              kind = "ObjectStore";
            }
            {
              group = "volsync.backube";
              kind = "ReplicationSource";
              version = "v1alpha1";
            }
            {
              group = "ceph.rook.io";
              kind = "CephCluster";
            }
          ];
    }
  );

  # The two providers the server copies its own state to, on the watcher at addresses of their own; its nginx holds
  # port 80.
  s3Address = n: "192.168.1.10${toString n}";
  s3Port = 9000;
  platformBucket = "test-platform";
in
pkgs.testers.runNixOSTest {
  name = "suveraen";

  nodes = {
    watcher =
      { lib, nodes, ... }:
      {
        imports = [
          module
          watching.module
          (import ./providers.nix {
            cluster = null;
            platform = {
              bucket = platformBucket;
              hosts = [ nodes.server.networking.hostName ];
            };
            address = s3Address;
            port = s3Port;
          })
        ];

        # The server's IPv6 node address is on the test network's link, but outside its prefix.
        networking.interfaces.eth1.ipv6.routes = map (address: {
          inherit address;
          prefixLength = 128;
        }) (lib.filter (lib.hasInfix ":") nodes.server.suveraen.cluster.nodeIP);

        environment.systemPackages = [
          pkgs.netcat
          pkgs.jq
          # What the operator restores the server with.
          pkgs.rclone
          pkgs.age
          pkgs.unzip
        ];

        suveraen = {
          adminKeys = [ adminKey ];
          watcher = {
            servers = [ "server" ];
            heartbeatTimeout = "30s";
            unlockPorts = [
              {
                name = "server";
                address = nodes.server.networking.primaryIPAddress;
              }
            ];
          };
        };
      };

    server =
      { config, nodes, ... }:
      {
        imports = [
          module
          ./vm-server.nix
          ./vm-ceph.nix
        ];

        virtualisation = {
          memorySize = 2560;
          diskSize = 4096;
          cores = 2;
        };

        # The test starts these far more often than their timers do.
        systemd.services.host-checks.startLimitIntervalSec = 0;
        systemd.services.offsite.startLimitIntervalSec = 0;
        systemd.services.offsite-collect.startLimitIntervalSec = 0;
        systemd.services.suveraen-metrics-textfile-containers.startLimitIntervalSec = 0;

        networking.hosts = {
          ${nodes.watcher.networking.primaryIPAddress} = [
            "alerts.test"
            "status.test"
          ];
          ${s3Address 1} = [ "s3-1.test" ];
          ${s3Address 2} = [ "s3-2.test" ];
        };

        # A name only the node's own resolver knows, to show pods resolve through it.
        services.unbound.settings.server.local-data = [ ''"probe.test. A 192.0.2.53"'' ];

        # Stands in for the second alert channel, which would live on another machine.
        services.ntfy-sh = {
          enable = true;
          environmentFile = "${secrets}/ntfy.env";
          settings = {
            base-url = "http://fallback.test";
            listen-http = "127.0.0.1:2587";
          };
        };

        environment.systemPackages = [
          pkgs.netcat
          pkgs.jq
          pkgs.git
        ];

        suveraen = {
          adminKeys = [ adminKey ];
          source = {
            inherit repository;
            signers = [ signer ];
          };
          cluster = {
            inherit path;
            sopsAgeKeyFile = toString (pkgs.writeText "age-key" "AGE-SECRET-KEY-TEST");
            # Low enough for one client to reach at once.
            edge = {
              rate = 5;
              burst = 10;
            };
          };
          checks.files.probe = {
            path = "/var/lib/backup-probe";
            maxAge = "1h";
          };
          # So that what the rules find comes, and goes, within minutes.
          metrics = {
            interval = "15s";
            holdFor = "1m";
          };
          # A bounded dataset, which the test mounts as one, the VM having no pool.
          storage.unsnapshotted.probe = {
            path = "/var/lib/dataset-probe";
            quota = "16M";
          };
          offsite = {
            recipients = [ keys.snakeOilEd25519PublicKey ];
            targets = pkgs.lib.genAttrs [ "1" "2" ] (n: {
              endpoint = "http://s3-${n}.test:${toString s3Port}";
              region = "us-east-1";
              bucket = platformBucket;
              credentialsFile = toString (
                pkgs.writeText "offsite-${n}" ''
                  AWS_ACCESS_KEY_ID=${config.networking.hostName}-${n}
                  AWS_SECRET_ACCESS_KEY=${config.networking.hostName}-${n}-test-secret
                ''
              );
            });
          };
          alerts = watching.alerts // {
            fallback = {
              urlFile = toString (pkgs.writeText "fallback-url" "http://127.0.0.1:2587/fallback");
              tokenFile = "${secrets}/publisher-token";
            };
            retrySeconds = 5;
            heartbeat = {
              url = "http://status.test/api/v1/endpoints/servers_server/external";
              tokenFile = "${secrets}/heartbeat-token";
              interval = "10s";
            };
          };
        };
      };
  };

  testScript =
    { nodes, ... }:
    let
      # The server's own upgrade reference and resolve step, pointed at a repository inside the VM.
      inVM = builtins.replaceStrings [ repository ] [ "file:///srv/release" ];
      releaseFlake = pkgs.lib.escapeShellArg (inVM nodes.server.suveraen.source.flake);
      resolve = inVM nodes.server.systemd.services.nixos-upgrade.preStart;
      inherit (nodes.server.systemd.services.nixos-upgrade) postStart;
      staleDays = toString (nodes.server.suveraen.upgrade.staleAfterDays + 1);
      unlock = pkgs.lib.head nodes.watcher.suveraen.watcher.unlockPorts;
      # What pods find of the host's ports: the mirror's too, at the node's addresses and the resolver's, each beside a
      # port pods reach there, so that a probe that can't reach the address at all doesn't pass for the port closed.
      hostPorts =
        let
          node = nodes.server.networking.primaryIPAddress;
          inherit (nodes.server.suveraen.cluster.nodeServices) resolver;
          mirror = toString nodes.server.suveraen.mirror.port;
        in
        [
          "open ${node} 6443"
          "closed ${node} 10250"
          "open ${node} 22"
          # etcd answers on the node's address, but only to the API server.
          "closed ${node} 2379"
        ]
        ++ pkgs.lib.concatMap (address: [
          "open ${address} 6443"
          "closed ${address} ${mirror}"
        ]) nodes.server.suveraen.cluster.nodeIP
        ++ [
          "open ${resolver} 53"
          "closed ${resolver} ${mirror}"
        ];
      # Each packet to the Services' ranges that is forwarded or leaves the host, where the e2e records what pods try
      # out of the uplink: past kube-proxy's translation, before any firewall.
      unrouted =
        let
          inherit (nodes.server.suveraen.cluster) serviceCIDRs;
          counted = family: cidrs: "${family} daddr { ${pkgs.lib.concatStringsSep ", " cidrs} } counter";
          rules = ''
            ${counted "ip" (pkgs.lib.filter (cidr: !pkgs.lib.hasInfix ":" cidr) serviceCIDRs)}
            ${counted "ip6" (pkgs.lib.filter (pkgs.lib.hasInfix ":") serviceCIDRs)}
          '';
        in
        pkgs.writeText "unrouted.nft" ''
          table inet unrouted {
            chain forward {
              type filter hook forward priority filter - 10; policy accept;
              ${rules}
            }
            chain output {
              type filter hook output priority filter - 10; policy accept;
              ${rules}
            }
          }
        '';
      # The node's refusals as administratively prohibited, which only the cluster's table for echo requests sends, and
      # each echo request and neighbour solicitation it forwards to the watcher.
      echoes =
        let
          inherit (nodes.watcher.networking) primaryIPAddress primaryIPv6Address;
        in
        pkgs.writeText "echoes.nft" ''
          table inet echoes {
            counter refused4 {}
            counter refused6 {}
            counter forwarded4 {}
            counter forwarded6 {}
            counter solicited6 {}
            chain output {
              type filter hook output priority filter - 10; policy accept;
              icmp type destination-unreachable icmp code admin-prohibited counter name refused4
              icmpv6 type destination-unreachable icmpv6 code admin-prohibited counter name refused6
            }
            chain forward {
              type filter hook forward priority filter - 10; policy accept;
              ip daddr ${primaryIPAddress} icmp type echo-request counter name forwarded4
              ip6 daddr ${primaryIPv6Address} icmpv6 type echo-request counter name forwarded6
              ip6 daddr ${primaryIPv6Address} icmpv6 type nd-neighbor-solicit counter name solicited6
            }
          }
        '';
      # A neighbour solicitation for an address, sent to it, which busybox can't make.
      solicit = pkgs.writers.writePython3 "solicit" { flakeIgnore = [ "E501" ]; } ''
        import socket
        import sys

        address = sys.argv[1]
        icmp = socket.socket(socket.AF_INET6, socket.SOCK_RAW, socket.IPPROTO_ICMPV6)
        # Its type, its code, the checksum the kernel fills in, four reserved bytes, and the address asked after.
        icmp.sendto(bytes([135, 0, 0, 0, 0, 0, 0, 0]) + socket.inet_pton(socket.AF_INET6, address), (address, 0))
      '';
    in
    ''
      import ipaddress
      import json
      import re
      import secrets
      import shlex

      ${watching.reading}
      start_all()
      # The checks and copies run when the test says.
      server.succeed("systemctl stop host-checks.timer offsite.timer")

      watcher.wait_for_unit("ntfy-sh.service")
      watcher.wait_for_unit("gatus.service")
      # Gatus silently drops an alerting provider it considers invalid.
      watcher.wait_until_succeeds("journalctl -u gatus | grep -F 'configuredProviders=[ntfy]'")
      watcher.wait_for_unit("nginx.service")
      watcher.wait_until_succeeds("curl -fsS http://127.0.0.1:8080/health")
      watcher.wait_until_succeeds("curl -fsS http://127.0.0.1:2586/v1/health")
      server.wait_for_unit("k3s.service")

      with subtest("The node is Ready and dual-stack, and holds pods to network policies within a minute of it"):
          server.wait_until_succeeds(
              "kubectl get node server -o jsonpath='{.status.conditions[?(@.type==\"Ready\")].status}' | grep True",
              timeout=600,
          )
          server.wait_until_succeeds(
              "journalctl -b -u k3s --no-pager | grep -qF 'Starting network policy controller'", timeout=60
          )
          server.wait_until_succeeds("kubectl get node server -o jsonpath='{.spec.podCIDRs}' | grep fd42", timeout=120)

      def stored_with_secretbox():
          prefixes = server.succeed("secret-prefixes").split()
          assert prefixes == ["k8s:enc:secretbox:v1:secretboxkey:"], prefixes

      with subtest("Secrets are encrypted at rest with secretbox"):
          status = json.loads(server.succeed("k3s secrets-encrypt status -o json"))
          assert status.get("enable") and status["activekey"] == "XSalsa20-POLY1305 secretboxkey", status
          stored_with_secretbox()

      with subtest("Flux is installed, its controllers on the digests the release pins, and follows the repository"):
          server.wait_until_succeeds("kubectl -n flux-system get deployment source-controller", timeout=300)
          server.wait_until_succeeds(
              "kubectl -n flux-system get gitrepository suveraen -o jsonpath='{.spec.url}' | grep -F '${repository}'"
          )
          # k3s applies its manifests one by one; the Kustomization may come a little after the GitRepository.
          server.wait_until_succeeds(
              "kubectl -n flux-system get kustomization cluster -o jsonpath='{.spec.path}' | grep -F '${path}'"
          )
          server.wait_until_succeeds("kubectl -n flux-system get secret sops-age", timeout=300)
          pins = ${builtins.toJSON (pkgs.lib.importJSON ../nixos/flux-images.json)}
          images = server.succeed(
              "kubectl -n flux-system get deployments -o json | jq -r '.items[] | .. | objects | select(has(\"image\")) | .image'"
          ).split()
          assert sorted(images) == sorted(f"{image}@{digest}" for image, digest in pins.items()), images

      with subtest("Ceph's disks have stable names and DB volumes, each filling a group of its own on an array over both disks that keeps a write-intent bitmap, and k3s keeps no volumes"):
          server.wait_for_unit("osd-db-volumes.service")
          for module in ["rbd", "dm_crypt"]:
              server.succeed(f"grep -q '^{module} ' /proc/modules")
          disks = ${builtins.toJSON nodes.server.suveraen.storage.ceph.disks}
          assert len(disks) == 3, disks
          for slot, disk in enumerate(disks):
              server.succeed(f"test $(readlink -f /dev/disk/by-osd/osd{slot}) = $(readlink -f {disk})")
              volume = f"/dev/disk/by-osd/osd{slot}-db"
              server.succeed(f"test $(readlink -f {volume}) = $(readlink -f /dev/osd{slot}-db/db)")
              counts = server.succeed(f"vgs --noheadings -o pv_count,lv_count,vg_free_count osd{slot}-db").split()
              assert counts == ["1", "1", "0"], (slot, counts)
              # On a partition of the array over the test's stand-ins for the two system disks.
              below = server.succeed(f"lsblk -snro NAME,TYPE $(readlink -f {volume})").split("\n")
              assert below[0].endswith(" lvm") and below[1].endswith(" part") and below[2].endswith(" raid1"), below
              for half in range(2):
                  name = server.succeed(f"basename $(readlink -f /dev/disk/by-id/virtio-db{half})").strip()
                  assert f"{name} disk" in below, (slot, below)
          server.succeed("mdadm --detail /dev/md/osd-db | grep -q 'Intent Bitmap : Internal'")
          server.fail("test -e /dev/disk/by-osd/osd3")
          server.succeed("test ! -e /var/lib/rancher/k3s/server/manifests/local-storage.yaml")
          server.succeed("test -z \"$(kubectl get storageclass -o name)\"")

      with subtest("Rights in a namespace don't extend to Flux, which acts there only with that namespace's own account and takes charts from nowhere but the release"):
          def controller_args(controller):
              return json.loads(server.succeed(
                  f"kubectl -n flux-system get deployment {controller} -o jsonpath='{{.spec.template.spec.containers[0].args}}'"
              ))

          for controller in ["kustomize-controller", "notification-controller"]:
              assert "--no-cross-namespace-refs=true" in controller_args(controller), controller
          for controller in ["kustomize-controller", "helm-controller"]:
              assert "--default-service-account=default" in controller_args(controller), controller
          # helm-controller alone reads charts from flux-system, held to the release's own by release-sources.
          helm_args = controller_args("helm-controller")
          assert not [a for a in helm_args if a.startswith("--no-cross-namespace-refs")], helm_args
          server.succeed("kubectl -n flux-system get kustomization cluster -o jsonpath='{.spec.serviceAccountName}' | grep -x kustomize-controller")
          server.succeed(
              "kubectl create namespace member && kubectl -n member create serviceaccount member"
              " && kubectl -n member create rolebinding member --clusterrole=admin --serviceaccount=member:member"
          )
          member = "-n member --as=system:serviceaccount:member:member"
          server.wait_until_succeeds(f"kubectl auth can-i create deployments {member}")
          kinds = server.succeed("kubectl get crd -o name | grep -F .toolkit.fluxcd.io | cut -d/ -f2").split()
          assert len(kinds) >= 4, kinds
          for kind in kinds:
              server.fail(f"kubectl auth can-i create {kind} {member}")

      with subtest("Flux takes nothing but the signed release: one GitRepository, and charts built from it in flux-system"):
          server.succeed("kubectl apply -f ${../kubernetes/platform/policies/app/release-sources.yaml}")

          def flux_object(kind, namespace, spec, name="probe"):
              group = "helm.toolkit.fluxcd.io/v2" if kind == "HelmRelease" else "source.toolkit.fluxcd.io/v1"
              return {"apiVersion": group, "kind": kind, "metadata": {"name": name, "namespace": namespace}, "spec": spec}

          def flux_release(where, kind, name, **ref):
              return flux_object("HelmRelease", where, {"interval": "1h", "chartRef": {"kind": kind, "name": name} | ref})

          def flux_chart(namespace="flux-system", **spec):
              built = {"interval": "12h", "chart": "./kubernetes/platform/probe/vendor/probe",
                       "sourceRef": {"kind": "GitRepository", "name": "suveraen"}}
              return flux_object("HelmChart", namespace, built | spec)

          # As Flux applies the release, with its own cluster-wide account.
          def as_flux(candidate):
              return (
                  f"echo {shlex.quote(json.dumps(candidate))}"
                  " | kubectl create --dry-run=server -f - --as=system:serviceaccount:flux-system:kustomize-controller"
              )

          admitted_sources = [
              flux_release("member", "HelmChart", "app-template-5", namespace="flux-system"),
              flux_release("flux-system", "HelmChart", "probe"),
              flux_release("flux-system", "HelmChart", "probe", namespace="flux-system"),
              flux_chart(),
              flux_chart(reconcileStrategy="ChartVersion"),
          ]
          refused_sources = [
              flux_release("member", "OCIRepository", "probe"),
              flux_release("member", "HelmChart", "probe"),
              flux_release("member", "HelmChart", "probe", namespace="default"),
              flux_release("member", "OCIRepository", "probe", namespace="flux-system"),
              flux_release("member", "ExternalArtifact", "probe", namespace="flux-system"),
              flux_object("HelmRelease", "flux-system", {
                  "interval": "1h", "chart": {"spec": {"chart": "probe", "sourceRef": {"kind": "GitRepository", "name": "suveraen"}}},
              }),
              flux_object("GitRepository", "flux-system", {"interval": "1h", "url": "https://example.invalid/other.git"}),
              flux_object("GitRepository", "member", {"interval": "1h", "url": "${repository}"}, name="suveraen"),
              flux_object("OCIRepository", "flux-system", {"interval": "1h", "url": "oci://example.invalid/probe"}),
              flux_object("HelmRepository", "flux-system", {"interval": "1h", "url": "https://example.invalid/charts"}),
              flux_object("Bucket", "flux-system", {"interval": "1h", "bucketName": "probe", "endpoint": "example.invalid"}),
              flux_object("ExternalArtifact", "flux-system", {}),
              flux_chart(reconcileStrategy="Revision"),
              flux_chart(valuesFiles=["./kubernetes/platform/probe/vendor/probe/values.yaml"]),
              flux_chart("member"),
              flux_chart(sourceRef={"kind": "HelmRepository", "name": "suveraen"}),
              flux_chart(sourceRef={"kind": "GitRepository", "name": "other"}),
          ]
          # The policy takes a moment to load after it's created.
          server.wait_until_fails(as_flux(refused_sources[0]))
          for candidate in admitted_sources:
              server.succeed(as_flux(candidate))
          # The release's own GitRepository, whose metadata Flux changes, and whose spec only the servers do, as cluster
          # admins.
          server.succeed(
              "kubectl -n flux-system label gitrepository suveraen probe=true --dry-run=server"
              " --as=system:serviceaccount:flux-system:kustomize-controller"
          )
          moved = "kubectl -n flux-system patch gitrepository suveraen --type=merge --dry-run=server" \
              " -p '{\"spec\": {\"url\": \"https://example.invalid/other.git\"}}'"
          server.succeed(moved)
          # Made already on its way out, which server-side apply alone keeps.
          dying = flux_object("OCIRepository", "flux-system", {"interval": "1h", "url": "oci://example.invalid/probe"})
          dying["metadata"] |= {"finalizers": ["finalizers.fluxcd.io"], "deletionTimestamp": "2026-01-01T00:00:00Z"}
          refused_changes = [
              f"{moved} --as=system:serviceaccount:flux-system:kustomize-controller",
              f"echo {shlex.quote(json.dumps(dying))} | kubectl apply --server-side --dry-run=server -f -"
              " --as=system:serviceaccount:flux-system:kustomize-controller",
          ]
          for candidate in [as_flux(c) for c in refused_sources] + refused_changes:
              out = server.fail(f"{candidate} 2>&1")
              assert "ValidatingAdmissionPolicy 'release-sources'" in out, (candidate, out)

      # The busybox k3s loads with its own images, by the digest k3s names it with beside its tag, as pinned-images has
      # pods name their images; pods here run it without a pull.
      busybox = server.succeed("k3s crictl images -o json | jq -r '.images[].repoDigests[]?' | grep busybox | head -n1").strip()
      assert re.search(r"@sha256:[0-9a-f]{64}$", busybox), busybox

      # A pod as the restricted standard has it, that runs busybox.
      def pod(namespace, priority=None):
          spec = {
              "securityContext": {"runAsNonRoot": True, "runAsUser": 65534, "seccompProfile": {"type": "RuntimeDefault"}},
              "containers": [
                  {
                      "name": "probe",
                      "image": busybox,
                      "imagePullPolicy": "Never",
                      "securityContext": {"allowPrivilegeEscalation": False, "capabilities": {"drop": ["ALL"]}},
                  }
              ],
          }
          if priority:
              spec["priorityClassName"] = priority
          return {"apiVersion": "v1", "kind": "Pod", "metadata": {"name": "probe", "namespace": namespace}, "spec": spec}

      with subtest("Pods must meet the restricted Pod Security Standard unless the platform labels their namespace"):
          out = server.fail(f"kubectl run root --image={busybox} --image-pull-policy=Never --restart=Never {member} 2>&1")
          assert "violates PodSecurity" in out, out
          server.succeed(f"echo {shlex.quote(json.dumps(pod('member')))} | kubectl create --dry-run=server -f - {member}")
          out = server.fail(f"kubectl label namespace member pod-security.kubernetes.io/enforce=privileged {member} 2>&1")
          assert "forbidden" in out, out
          # Flux's own pods are created, so they meet the standard too.
          server.wait_until_succeeds("test $(kubectl -n flux-system get pods --no-headers | wc -l) -ge 4", timeout=120)

      # What an account may do in a namespace beside what every account may, as it asks, so no grant joins these unseen.
      def rules_of(account, namespace):
          review = {
              "apiVersion": "authorization.k8s.io/v1",
              "kind": "SelfSubjectRulesReview",
              "spec": {"namespace": namespace},
          }
          answer = json.loads(server.succeed(
              f"echo {shlex.quote(json.dumps(review))}"
              # Validating it would have kubectl list the CRDs as the account, which it rightly may not.
              f" | kubectl create -f - -o json --validate=false --as=system:serviceaccount:{account}"
          ))
          return sorted(
              (r["apiGroups"], r["resources"], r.get("resourceNames", []), r["verbs"])
              for r in answer["status"]["resourceRules"]
              if not set(r["apiGroups"]) <= {"authorization.k8s.io", "authentication.k8s.io"}
          )

      with subtest("An app's charts reach only its namespace, and can't widen who may act there or publish ports"):
          server.succeed(
              "kubectl apply -f ${../kubernetes/platform/policies/app/flux-app.yaml}"
              " -f ${../kubernetes/platform/policies/app/rolebinding-subjects.yaml}"
              " -f ${../kubernetes/platform/policies/app/published-services.yaml}"
          )
          # What components/app sets up in every app namespace.
          server.succeed(
              "kubectl create namespace app && kubectl label namespace app suveraen/tier=app"
              " && kubectl -n app create serviceaccount flux-deployer"
              " && kubectl -n app create rolebinding flux-deployer --clusterrole=flux-app --serviceaccount=app:flux-deployer"
          )
          deployer = "-n app --as=system:serviceaccount:app:flux-deployer"
          server.wait_until_succeeds(f"kubectl auth can-i create deployments {deployer}")
          rules = rules_of("app:flux-deployer", "app")
          every =["get", "list", "watch", "create", "update", "patch", "delete"]
          assert rules == sorted([
              ([""], ["configmaps", "secrets", "services", "serviceaccounts", "persistentvolumeclaims", "pods"], [], every),
              ([""], ["pods/log", "endpoints"], [], ["get", "list", "watch"]),
              (["", "events.k8s.io"], ["events"], [], ["get", "list", "watch", "create", "patch"]),
              (["discovery.k8s.io"], ["endpointslices"], [], ["get", "list", "watch"]),
              (["apps"], ["deployments", "statefulsets"], [], every),
              (["apps"], ["replicasets", "controllerrevisions"], [], ["get", "list", "watch"]),
              (["batch"], ["jobs", "cronjobs"], [], every),
              (["policy"], ["poddisruptionbudgets"], [], every),
              (["coordination.k8s.io"], ["leases"], [], every),
              (["rbac.authorization.k8s.io"], ["roles", "rolebindings"], [], every),
          ]), rules
          for denied in [
              "create networkpolicies",
              "create ingresses",
              "create daemonsets",
              "create limitranges",
              "create resourcequotas",
              "create pods --subresource=exec",
              "patch namespaces",
              "create clusterrolebindings",
              "create customresourcedefinitions",
              "create helmreleases.helm.toolkit.fluxcd.io",
          ]:
              server.fail(f"kubectl auth can-i {denied} {deployer}")
          server.fail("kubectl auth can-i create deployments -n default --as=system:serviceaccount:app:flux-deployer")

          # Policies take a moment to load after they're created.
          def refused(cmd, policy):
              server.wait_until_fails(cmd)
              out = server.fail(f"{cmd} 2>&1")
              assert f"ValidatingAdmissionPolicy '{policy}'" in out, out

          refused(
              f"kubectl create rolebinding wide --clusterrole=flux-app --group=system:authenticated --dry-run=server {deployer}",
              "rolebinding-subjects",
          )
          refused(
              f"kubectl create rolebinding other --clusterrole=flux-app --serviceaccount=default:default --dry-run=server {deployer}",
              "rolebinding-subjects",
          )
          server.succeed(f"kubectl create rolebinding own --clusterrole=flux-app --serviceaccount=app:own --dry-run=server {deployer}")
          for kind in ["loadbalancer", "nodeport"]:
              refused(f"kubectl create service {kind} published --tcp=80 --dry-run=server {deployer}", "published-services")
          server.succeed(f"kubectl create service clusterip internal --tcp=80 --dry-run=server {deployer}")
          server.succeed(
              "kubectl create namespace published && kubectl label namespace published suveraen/publish=true"
              " && kubectl -n published create service loadbalancer published --tcp=80 --dry-run=server"
          )

      with subtest("Pods run only images named by digest, ephemeral containers and image volumes too"):
          tagged = server.succeed("k3s crictl images -o json | jq -r '.images[].repoTags[]?' | grep busybox | head -n1").strip()
          # Made by tag before the policy, as a pod of the first install could be.
          before = pod("member")
          before["metadata"]["name"] = "tagged"
          [container] = before["spec"]["containers"]
          container |= {"image": tagged, "command": ["sleep", "3600"]}
          server.succeed(f"echo {shlex.quote(json.dumps(before))} | kubectl create -f -")
          server.succeed("kubectl apply -f ${../kubernetes/platform/policies/app/pinned-images.yaml}")

          def dry_pod(namespace="member", image=busybox, **spec):
              obj = pod(namespace)
              obj["spec"]["containers"][0]["image"] = image
              obj["spec"] |= spec
              return f"echo {shlex.quote(json.dumps(obj))} | kubectl create --dry-run=server -f -"

          refused(dry_pod(image=tagged), "pinned-images")
          server.succeed(dry_pod())
          refused(dry_pod(initContainers=[pod("member")["spec"]["containers"][0] | {"name": "init", "image": tagged}]), "pinned-images")
          # Mounted as a volume, which the restricted standard allows.
          refused(dry_pod(volumes=[{"name": "tools", "image": {"reference": tagged}}]), "pinned-images")
          server.succeed(dry_pod(volumes=[{"name": "tools", "image": {"reference": busybox}}]))
          # k3s's own pods, whose images the servers load by tag from k3s's release tarball.
          server.succeed(dry_pod("kube-system", tagged))

          # As kubectl debug adds one, as a dry run, whatever the kubelet has changed of the pod since.
          def ephemeral(image):
              obj = json.loads(server.succeed("kubectl -n member get pod tagged -o json"))
              del obj["metadata"]["resourceVersion"]
              obj["spec"]["ephemeralContainers"] = [pod("member")["spec"]["containers"][0] | {"name": "debug", "image": image}]
              path = "/api/v1/namespaces/member/pods/tagged/ephemeralcontainers?dryRun=All"
              return f"echo {shlex.quote(json.dumps(obj))} | kubectl replace --raw {shlex.quote(path)} -f -"

          refused(ephemeral("busybox:musl"), "pinned-images")
          server.succeed(ephemeral(busybox))
          # The pod made by tag still takes a change of its metadata, and busybox by digest, but no other tag.
          server.succeed("kubectl -n member label pod tagged probe=x --dry-run=server")
          server.succeed(f"kubectl -n member set image pod/tagged probe={busybox} --dry-run=server")
          refused("kubectl -n member set image pod/tagged probe=busybox:musl --dry-run=server", "pinned-images")
          server.succeed("kubectl -n member delete pod tagged --wait=false")

      with subtest("No Service takes external IPs, which would be forwarded before the host firewall sees them"):
          out = server.fail(
              """echo '{"apiVersion":"v1","kind":"Service","metadata":{"name":"external","namespace":"default"},"""
              """"spec":{"ports":[{"port":80}],"externalIPs":["192.0.2.1"]}}' | kubectl create --dry-run=server -f - 2>&1"""
          )
          assert "externalIPs" in out, out
          # The added plugin comes on top of the one k3s enables itself.
          server.succeed("journalctl -u k3s | grep -F -- --enable-admission-plugins=NodeRestriction")

      with subtest("Pods get a process limit and the default seccomp filter"):
          kubelet = json.loads(server.succeed("kubectl get --raw /api/v1/nodes/server/proxy/configz"))["kubeletconfig"]
          assert kubelet["podPidsLimit"] == ${toString nodes.server.services.k3s.extraKubeletConfig.podPidsLimit}, kubelet
          assert kubelet["seccompDefault"], kubelet

      with subtest("A poweroff waits while the kubelet stops pods by priority, for as long as its groups take"):
          groups = ${builtins.toJSON nodes.server.services.k3s.extraKubeletConfig.shutdownGracePeriodByPodPriority}
          assert kubelet["shutdownGracePeriodByPodPriority"] == groups, kubelet
          login = "org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager"
          delay = json.loads(server.succeed(f"busctl --json=short get-property {login} InhibitDelayMaxUSec"))["data"]
          assert delay == ${toString nodes.server.services.logind.settings.Login.InhibitDelayMaxSec} * 10**6, delay
          assert delay > sum(g["shutdownGracePeriodSeconds"] for g in groups) * 10**6, (delay, groups)

          def held(_):
              inhibitors = json.loads(server.succeed(f"busctl --json=short call {login} ListInhibitors"))["data"][0]
              return any(i[:2] == ["shutdown", "kubelet"] and i[3] == "delay" for i in inhibitors)

          retry(held, timeout_seconds=120)
          # The limit is logind's own, and the kubelet's first start, which it never tries again, took the lock.
          server.fail("test -e /etc/systemd/logind.conf.d/99-kubelet.conf")
          server.fail("journalctl -u k3s --no-pager | grep -F 'Failed to start node shutdown manager'")

      with subtest("Flux and the server only deploy commits signed by a release signer"):
          server.succeed("kubectl -n flux-system get gitrepository suveraen -o jsonpath='{.spec.verify.mode}' | grep -x HEAD")
          secret = server.succeed(
              "kubectl -n flux-system get gitrepository suveraen -o jsonpath='{.spec.verify.secretRef.name}'"
          ).strip()
          server.wait_until_succeeds(
              f"kubectl -n flux-system get secret {secret} -o jsonpath='{{.data.signer-0\\.sshpub}}'"
              " | base64 -d | grep -x '${pkgs.lib.concatStringsSep " " (pkgs.lib.take 2 (pkgs.lib.splitString " " signer))}'",
              timeout=120,
          )
          release_flake = """${releaseFlake}"""
          resolve = """${resolve}"""
          record = """${postStart}"""
          server.succeed(
              "install -m 600 ${keys.snakeOilEd25519PrivateKey} /root/signer"
              " && install -m 600 ${keys.snakeOilPrivateKey} /root/other && ssh-keygen -y -f /root/other > /root/other.pub"
              " && mkdir -p /run/suveraen-upgrade /var/lib/suveraen-upgrade"
              " && git init -q -b main /srv/release && cd /srv/release"
              " && git config user.name test && git config user.email test@example.org && git config gpg.format ssh"
              " && echo '{ outputs = _: { release = \"signed\"; }; }' > flake.nix && git add flake.nix"
              " && git -c user.signingkey=/root/signer commit -qS -m signed"
          )
          server.succeed(f"nix eval --raw {release_flake}#release | grep -x signed")
          server.succeed(f"{resolve} && grep -q '&rev=' /run/suveraen-upgrade/flake && {record}")
          # A newer signed release is taken; resetting the branch back to the older one isn't.
          server.succeed("cd /srv/release && git -c user.signingkey=/root/signer commit -q --allow-empty -S -m second")
          server.succeed(f"{resolve} && {record}")
          server.succeed("cd /srv/release && git reset -q --hard HEAD~1")
          server.fail(resolve)
          server.succeed("cd /srv/release && git reset -q --hard ORIG_HEAD")
          server.succeed("cd /srv/release && git commit -q --allow-empty -m unsigned")
          server.fail(f"nix eval --raw {release_flake}#release")
          server.fail(resolve)
          server.succeed("cd /srv/release && git -c user.signingkey=/root/other commit -q --allow-empty -S -m other")
          server.fail(f"nix eval --raw {release_flake}#release")

      stun_port = ${toString nodes.server.suveraen.cluster.stun.port}
      stunclient = "${pkgs.coturn}/bin/turnutils_stunclient"

      with subtest("Only SSH, web and STUN ports are open from outside, coturn holds STUN's alone, and the firewall keeps no record of what it refuses"):
          watcher.succeed("nc -z -w 5 server 22")
          watcher.fail("nc -z -w 5 server 6443")
          watcher.fail("nc -z -w 5 server 10250")
          node_addresses = [ipaddress.ip_address(a) for a in ${builtins.toJSON nodes.server.suveraen.cluster.nodeIP}]
          # coturn keeps trying an address it can't bind yet, as an IPv6 one still checked for duplicates.
          for address in node_addresses:
              server.wait_until_succeeds(f"{stunclient} -t 1000 -p {stun_port} {address}", timeout=90)
          turnserver = set()
          for line in server.succeed("ss -Htuwlnp").splitlines():
              if '"turnserver"' in line:
                  netid, _, _, _, local, *_ = line.split()
                  turnserver.add((netid, local))
          assert turnserver == {
              ("udp", f"[{a}]:{stun_port}" if a.version == 6 else f"{a}:{stun_port}") for a in node_addresses
          }, turnserver
          # A binding request tells the watcher the address it came from, by either family.
          watcher_at = {
              4: "${nodes.watcher.networking.primaryIPAddress}",
              6: "${nodes.watcher.networking.primaryIPv6Address}",
          }
          for address in node_addresses:
              source = watcher_at[address.version]
              out = watcher.succeed(f"{stunclient} -t 5000 -p {stun_port} -L {source} {address}")
              assert f"UDP reflexive addr: {source}:" in out, out
          server.fail("journalctl -k -o cat | grep -F 'refused connection'")
          # NodePorts are forwarded before the host firewall sees them, so they only answer on loopback.
          server.succeed("kubectl -n kube-system rollout status deployment coredns --timeout=300s")
          server.succeed("kubectl -n kube-system expose deployment coredns --name=probe --type=NodePort --port=53 --protocol=TCP")
          port = server.succeed("kubectl -n kube-system get service probe -o jsonpath='{.spec.ports[0].nodePort}'").strip()
          server.wait_until_succeeds(f"nc -z -w 5 127.0.0.1 {port}")
          watcher.fail(f"nc -z -w 5 server {port}")

      with subtest("Hosts and pods resolve names through the node's own resolver"):
          for node in [server, watcher]:
              node.succeed("grep -qx 'nameserver 127.0.0.1' /etc/resolv.conf")
              node.fail("grep '^nameserver' /etc/resolv.conf | grep -vx -e 'nameserver 127.0.0.1' -e 'nameserver ::1'")
          server.succeed("getent hosts probe.test | grep -F 192.0.2.53")
          # The probes run as root and one on the host's network, which only a namespace the platform labels may do.
          server.succeed(
              "kubectl create namespace probe && kubectl label namespace probe pod-security.kubernetes.io/enforce=privileged"
          )
          server.succeed(
              f"kubectl -n probe run dns-probe --image={busybox} --image-pull-policy=Never --restart=Never --command -- nslookup probe.test."
          )
          server.wait_until_succeeds(
              "kubectl -n probe get pod dns-probe -o jsonpath='{.status.phase}' | grep -xE 'Succeeded|Failed'", timeout=120
          )
          server.succeed("kubectl -n probe logs dns-probe | grep -F 192.0.2.53")
          server.succeed(
              f"kubectl -n probe run dns-probe-host --image={busybox} --image-pull-policy=Never --restart=Never"
              """ --overrides='{"spec":{"hostNetwork":true}}' --command -- nslookup probe.test."""
          )
          server.wait_until_succeeds(
              "kubectl -n probe get pod dns-probe-host -o jsonpath='{.status.phase}' | grep -xE 'Succeeded|Failed'", timeout=120
          )
          server.succeed("kubectl -n probe logs dns-probe-host | grep -F 192.0.2.53")

      with subtest("On the host, pods reach the API server, the resolver and what is open to every source, SSH among it"):
          # k3s runs no metrics server, the one pod that would read the kubelet.
          apis = server.succeed("kubectl get apiservices -o name").split()
          assert not [api for api in apis if "metrics.k8s.io" in api], apis
          host_ports = ${builtins.toJSON hostPorts}
          probes = " ".join(",".join(line.split()[1:]) for line in host_ports)
          server.succeed(
              f"kubectl -n probe run host-ports --image={busybox} --image-pull-policy=Never --restart=Never --command -- sh -c"
              f" 'for probe in {probes}; do"
              " address=''${probe%,*} port=''${probe#*,}; timeout 10 nc -w 3 $address $port </dev/null"
              " && echo open $address $port || echo closed $address $port; done'"
          )
          server.wait_until_succeeds(
              "kubectl -n probe get pod host-ports -o jsonpath='{.status.phase}' | grep -xE 'Succeeded|Failed'", timeout=120
          )
          ports = server.succeed("kubectl -n probe logs host-ports").splitlines()
          assert not [line for line in host_ports if line not in ports], ports
          # Those that trust a pod's address hold only while the reverse-path filter is strict, whatever the default.
          server.succeed("nft list chain inet nixos-fw rpfilter | grep -F 'fib saddr . mark . iif '")

      with subtest("What a pod or the host sends to the Services' ranges that kube-proxy doesn't translate is refused at once and goes nowhere"):
          # A Service without endpoints, a port the cluster's DNS doesn't serve and, as for a Service kube-proxy hasn't
          # put in yet, of each range an address no Service holds: the API server hands out a range's first 256 only
          # once the rest are taken.
          server.succeed(
              "kubectl -n probe create service clusterip unserved --tcp=80 --dry-run=client -o json"
              """ | jq '.spec.ipFamilyPolicy = "RequireDualStack"' | kubectl create -f -"""
          )
          addresses = "-o jsonpath='{.spec.clusterIPs[*]}'"
          unserved = server.succeed(f"kubectl -n probe get service unserved {addresses}").split()
          dns = server.succeed(f"kubectl -n kube-system get service kube-dns {addresses}").split()
          allocated = server.succeed("kubectl get services -A -o jsonpath='{.items[*].spec.clusterIPs[*]}'").split()
          service_ranges = ${builtins.toJSON nodes.server.suveraen.cluster.serviceCIDRs}
          unheld = [str(ipaddress.ip_network(r)[200]) for r in service_ranges]
          assert not set(unheld) & set(allocated), allocated
          targets = unserved + dns + unheld
          server.succeed("nft -f ${unrouted}")
          # busybox's nc tells a refused connection only at -vv.
          server.succeed(
              f"kubectl -n probe run unrouted --image={busybox} --image-pull-policy=Never --restart=Never --command -- sh -c"
              f" 'for address in {' '.join(targets)}; do echo try $address; start=$(date +%s);"
              " timeout 10 nc -vv -w 5 $address 80 </dev/null 2>&1; echo took $(($(date +%s) - start));"
              " echo x | timeout 5 nc -u -w 1 $address 53 >/dev/null 2>&1; done'"
          )
          server.wait_until_succeeds(
              "kubectl -n probe get pod unrouted -o jsonpath='{.status.phase}' | grep -xE 'Succeeded|Failed'", timeout=120
          )
          out = server.succeed("kubectl -n probe logs unrouted")
          tries = {t.split()[0]: t for t in re.split(r"^try ", out, flags=re.M)[1:]}
          assert sorted(tries) == sorted(targets), out
          for said in tries.values():
              took = re.search(r"^took ([0-9]+)$", said, re.M)
              assert "Connection refused" in said and took and int(took[1]) <= 1, out
          for address in targets:
              status, said = server.execute(f"timeout 10 nc -v -w 5 {address} 80 </dev/null 2>&1")
              assert status == 1 and "Connection refused" in said, (address, status, said)
              server.execute(f"echo x | timeout 5 nc -u -w 1 {address} 53 >/dev/null 2>&1")
          # The UDP datagrams above show only here: what is refused never reaches these counters.
          counted = re.findall(r"packets ([0-9]+)", server.succeed("nft list table inet unrouted"))
          assert counted == ["0"] * 4, counted
          server.succeed("nft delete table inet unrouted && kubectl -n probe delete pod/unrouted service/unserved")

      with subtest("A pod's echo requests reach the node and other pods, and one to the watcher is refused at once and goes nowhere, as is a neighbour solicitation sent it from a pod, while the host still pings the watcher"):
          # Root, with the runtime's default capabilities: busybox pings from a raw socket alone. A tenant's pod pings
          # without them, through the ping sockets containerd opens to every pod's users.
          for name in ["pinger", "pinged"]:
              server.succeed(
                  f"kubectl -n probe run {name} --image={busybox} --image-pull-policy=Never --restart=Never --command --"
                  " sh -c 'trap exit TERM; sleep 3600 & wait'"
              )
          server.succeed("kubectl -n probe wait pod pinger pinged --for=condition=Ready --timeout=120s")
          pinged = server.succeed("kubectl -n probe get pod pinged -o jsonpath='{.status.podIPs[*].ip}'").split()
          assert len(pinged) == 2, pinged

          def pings(addresses, wait):
              return server.succeed(
                  f"kubectl -n probe exec pinger -- sh -c 'for address in {' '.join(addresses)}; do"
                  f" ping -c 1 -W {wait} $address >/dev/null && echo reached $address || echo missed $address; done'"
              ).splitlines()

          server.succeed("nft -f ${echoes}")
          # The node's own addresses, the resolver's among them, and the other pod's.
          reached = [
              *${builtins.toJSON nodes.server.suveraen.cluster.nodeIP},
              "${nodes.server.suveraen.cluster.nodeServices.resolver}",
              *pinged,
          ]
          said = pings(reached, 5)
          assert said == [f"reached {address}" for address in reached], said
          # kube-router lets a neighbour solicitation through as well, which a pod that may send raw packets can
          # address anywhere: one for the watcher, sent from the pinger's network.
          server.succeed(
              "nsenter -n -t $(k3s crictl inspect -o go-template --template '{{.info.pid}}'"
              " $(k3s crictl ps -q --name '^pinger$' --label io.kubernetes.pod.namespace=probe))"
              " ${solicit} ${nodes.watcher.networking.primaryIPv6Address}"
          )
          # busybox takes no error for an answer, so it waits out its time.
          watcher_addresses = [
              "${nodes.watcher.networking.primaryIPAddress}",
              "${nodes.watcher.networking.primaryIPv6Address}",
          ]
          said = pings(watcher_addresses, 1)
          assert said == [f"missed {address}" for address in watcher_addresses], said
          counters = server.succeed("nft list counters table inet echoes")
          counted = dict(re.findall(r"counter (\S+) \{\s*packets ([0-9]+)", counters))
          assert counted == {"refused4": "1", "refused6": "2", "forwarded4": "0", "forwarded6": "0", "solicited6": "0"}, counters
          for address in watcher_addresses:
              server.succeed(f"ping -c 1 -W 5 {address}")
          server.succeed("nft delete table inet echoes && kubectl -n probe delete pod pinger pinged")

      # The policies a namespace holds, by name, once k3s, which applies its manifests one by one, has put in those it
      # should.
      def policies_in(namespace, want):
          server.wait_until_succeeds(f"kubectl -n {namespace} get networkpolicy {' '.join(want)}", timeout=120)
          names = f"kubectl -n {namespace} get networkpolicy -o jsonpath='{{.items[*].metadata.name}}'"
          return sorted(server.succeed(names).split())

      server_ip = "${nodes.server.networking.primaryIPAddress}"
      node_resolver = "${nodes.server.suveraen.cluster.nodeServices.resolver}"

      # A pod that ends when told to.
      def sleeping(namespace):
          obj = pod(namespace)
          obj["spec"]["containers"][0]["command"] = ["sh", "-c", "trap exit TERM; sleep 3600 & wait"]
          return obj

      # busybox's nc tells a refused connection only at -vv.
      def try_port(namespace, target, name="probe"):
          return server.execute(
              f"kubectl -n {namespace} exec {name} -- sh -c 'timeout 10 nc -vv -w 3 {target} </dev/null' 2>&1"
          )

      # k3s's policy controller puts in a new pod's own rules a moment after the pod starts: each refusal is waited for,
      # and what the pod still reaches is tried once its rules hold it.
      def kept_out(namespace, target, name="probe"):
          def check(last):
              status, out = try_port(namespace, target, name)
              ok = status != 0 and "Connection refused" in out
              assert ok or not last, (namespace, name, target, status, out)
              return ok

          return check

      with subtest("Flux's namespace holds the server's network policies alone, under which its pods reach the cluster's DNS and, of the host, the API server alone"):
          api = "api-server-${nodes.server.networking.hostName}"
          want = sorted([api, "default-deny", "dns", "repository", "same-namespace"])
          policies = policies_in("flux-system", want)
          assert policies == want, policies
          # The repository's URL is https:// and names no port.
          ports = server.succeed(
              "kubectl -n flux-system get networkpolicy repository -o jsonpath='{.spec.egress[*].ports[*].port}'"
          ).split()
          assert ports == ["443"], ports
          # Of what a pod in the probe namespace, which no policy holds, reaches on the host above, a pod in Flux's
          # namespace reaches the API server alone.
          server.succeed(f"echo {shlex.quote(json.dumps(sleeping('flux-system')))} | kubectl create -f -")
          server.succeed("kubectl -n flux-system wait pod probe --for=condition=Ready --timeout=120s")
          # The host opens both to pods, SSH as it does to every source, so only the namespace's policies refuse them.
          for target in [f"{server_ip} 22", f"{node_resolver} 53"]:
              retry(kept_out("flux-system", target), timeout_seconds=120)
          status, out = try_port("flux-system", f"{server_ip} 6443")
          assert status == 0, (status, out)
          server.succeed("kubectl -n flux-system exec probe -- nslookup probe.test. | grep -F 192.0.2.53")
          server.succeed("kubectl -n flux-system delete pod probe")

      with subtest("k3s's namespace holds the server's network policies alone, under which CoreDNS reaches the API server and the node's resolver, and its other pods nothing"):
          api = "coredns-api-server-${nodes.server.networking.hostName}"
          want = sorted([api, "coredns", "default-deny-egress"])
          policies = policies_in("kube-system", want)
          assert policies == want, policies
          # Both of CoreDNS's policies select its pods, by the same labels.
          selected = [
              json.loads(server.succeed(
                  f"kubectl -n kube-system get networkpolicy {name} -o jsonpath='{{.spec.podSelector.matchLabels}}'"
              ))
              for name in ["coredns", api]
          ]
          ours = json.loads(server.succeed(
              "kubectl -n kube-system get deployment coredns -o jsonpath='{.spec.template.metadata.labels}'"
          ))
          assert selected[0] == selected[1] and selected[0].items() <= ours.items(), (selected, ours)
          # A pod in k3s's namespace, and one held to CoreDNS's policies that never becomes ready, so that the cluster's
          # DNS hands it no query. Of what a pod in the probe namespace, which no policy holds, reaches on the host
          # above, the first reaches nothing, and the second, once refused SSH, the API server, also at the Service's
          # address CoreDNS takes to it, and the resolver.
          like_coredns = sleeping("kube-system")
          like_coredns["metadata"].update(name="coredns-probe", labels=selected[0])
          like_coredns["spec"]["containers"][0]["readinessProbe"] = {"exec": {"command": ["false"]}}
          for obj in [sleeping("kube-system"), like_coredns]:
              server.succeed(f"echo {shlex.quote(json.dumps(obj))} | kubectl create -f -")
          server.succeed("kubectl -n kube-system wait pod probe --for=condition=Ready --timeout=120s")
          server.succeed(
              "kubectl -n kube-system wait pod coredns-probe --for=jsonpath='{.status.phase}'=Running --timeout=120s"
          )
          api_ports = [f"{address} 6443" for address in ${builtins.toJSON nodes.server.suveraen.cluster.nodeIP}]
          for target in [f"{server_ip} 22", f"{node_resolver} 53", *api_ports]:
              retry(kept_out("kube-system", target), timeout_seconds=120)
          retry(kept_out("kube-system", f"{server_ip} 22", "coredns-probe"), timeout_seconds=120)
          api_service = server.succeed("kubectl get service kubernetes -o jsonpath='{.spec.clusterIP}'").strip()
          for target in [f"{api_service} 443", f"{node_resolver} 53", *api_ports]:
              status, out = try_port("kube-system", target, "coredns-probe")
              assert status == 0, (target, status, out)
          server.succeed(
              f"kubectl -n kube-system exec coredns-probe -- nslookup probe.test. {node_resolver} | grep -F 192.0.2.53"
          )
          server.succeed("kubectl -n kube-system delete pod probe coredns-probe")

      with subtest("No network policy has an egress rule that names no peer, in any namespace"):
          server.succeed("kubectl apply -f ${../kubernetes/platform/policies/app/network-policies.yaml}")

          def network_policy(namespace="probe", **spec):
              obj = {
                  "apiVersion": "networking.k8s.io/v1",
                  "kind": "NetworkPolicy",
                  "metadata": {"name": "probe", "namespace": namespace},
                  "spec": {"podSelector": {}, **spec},
              }
              return f"echo {shlex.quote(json.dumps(obj))} | kubectl create --dry-run=server -f -"

          # Whatever its ports, beside a rule that names one, and in k3s's own namespace too.
          for namespace, egress in [
              ("probe", [{}]),
              ("probe", [{"ports": [{"protocol": "TCP", "port": 443}]}]),
              ("probe", [{"to": [{"podSelector": {}}]}, {}]),
              ("kube-system", [{}]),
          ]:
              refused(network_policy(namespace, policyTypes=["Egress"], egress=egress), "network-policies")
          server.succeed(network_policy(policyTypes=["Egress"], egress=[{"to": [{"podSelector": {}}]}]))
          # A policy that only closes the way out, and one on the way in alone, whose rules may name no peer.
          server.succeed(network_policy(policyTypes=["Ingress", "Egress"]))
          server.succeed(network_policy(policyTypes=["Ingress"], ingress=[{}]))

      with subtest("A load balancer with local traffic policy hands pods the client's own address"):
          # As the gateway's Service is (platform/gateway): ServiceLB only publishes the node's addresses, and
          # kube-proxy's rule for them hands a client's packets to a pod on that node, from the client's own address.
          server.succeed("k3s crictl images | grep -F rancher/klipper-lb")
          server.succeed("kubectl label namespace probe suveraen/publish=true")
          # The pod answers with the address each request came from, as it saw it.
          cgi = '#!/bin/sh\necho Content-Type: text/plain\necho\necho "$REMOTE_ADDR"\n'
          for obj in [
              {
                  "apiVersion": "v1",
                  "kind": "Pod",
                  "metadata": {"name": "lb-probe", "namespace": "probe", "labels": {"app": "lb-probe"}},
                  "spec": {
                      "containers": [{
                          "name": "httpd",
                          "image": busybox,
                          "imagePullPolicy": "Never",
                          "command": [
                              "sh", "-c", f"mkdir -p /www/cgi-bin && printf %s {shlex.quote(cgi)} > /www/cgi-bin/ip"
                              " && chmod +x /www/cgi-bin/ip && exec httpd -f -vv -p 8080 -h /www",
                          ],
                          "readinessProbe": {"tcpSocket": {"port": 8080}},
                      }],
                  },
              },
              {
                  "apiVersion": "v1",
                  "kind": "Service",
                  "metadata": {"name": "lb-probe", "namespace": "probe"},
                  "spec": {
                      "type": "LoadBalancer",
                      "ipFamilyPolicy": "PreferDualStack",
                      "externalTrafficPolicy": "Local",
                      "selector": {"app": "lb-probe"},
                      "ports": [{"port": 443, "targetPort": 8080}],
                  },
              },
          ]:
              server.succeed(f"echo {shlex.quote(json.dumps(obj))} | kubectl apply -f -")
          server.succeed("kubectl -n probe wait pod lb-probe --for=condition=Ready --timeout=300s")
          ingress = "kubectl -n probe get service lb-probe -o jsonpath='{.status.loadBalancer.ingress[*].ip}'"
          server.wait_until_succeeds(f"test $({ingress} | wc -w) = 2", timeout=300)
          published = {ipaddress.ip_address(a).version: a for a in server.succeed(ingress).split()}
          assert sorted(published) == [4, 6], published
          client = {
              4: ipaddress.ip_address("${nodes.watcher.networking.primaryIPAddress}"),
              6: ipaddress.ip_address("${nodes.watcher.networking.primaryIPv6Address}"),
          }

          def seen(version):
              address = published[version]
              host = f"[{address}]" if version == 6 else address
              # From the watcher's own address, not one of the providers' beside it.
              curl = f"curl -fsS -m 10 -g --interface {client[version]} http://{host}:443/cgi-bin/ip"
              try:
                  out = watcher.wait_until_succeeds(curl, timeout=120).strip()
              except Exception:
                  print(f"the watcher, at {client[version]}, got no answer from {address}:443")
                  explain()
                  raise
              try:
                  # busybox's httpd gives an IPv6 address in brackets, and its socket takes both families, so it sees an
                  # IPv4 client as a mapped IPv6 address.
                  at = ipaddress.ip_address(out.strip("[]"))
              except ValueError:
                  explain()
                  raise
              at = getattr(at, "ipv4_mapped", None) or at
              print(f"the watcher, at {client[version]}, reached {address}:443 and the pod saw it at {at}")
              return at

          # What rewrote or dropped the packets on the way: kube-proxy's and the host ports' rules, and those ServiceLB's
          # pod forwards by. Under the local policy that pod hands packets on to the node's NodePort, which this cluster
          # serves on loopback alone, so those go nowhere. Then the connections as conntrack holds them, whose reply
          # goes to the address the pod saw.
          def explain():
              chains = (
                  "'lb-probe|-A (PREROUTING|POSTROUTING|KUBE-SERVICES|KUBE-NODEPORTS|KUBE-POSTROUTING) "
                  "|-A (KUBE-EXT|KUBE-SVL|CNI-HOSTPORT|CNI-DN)-'"
              )
              svclb = "k3s crictl pods -q --label svccontroller.k3s.cattle.io/svcname=lb-probe"
              for cmd in [
                  "kubectl -n probe logs lb-probe --tail=20",
                  "kubectl -n kube-system get pods -o wide -l svccontroller.k3s.cattle.io/svcname=lb-probe",
                  "kubectl -n probe get service lb-probe -o yaml",
                  *[f"${pkgs.iptables}/bin/{save} -t nat | grep -E {chains}" for save in ["iptables-save", "ip6tables-save"]],
                  f"for pod in $({svclb}); do for c in $(k3s crictl ps -q --pod $pod); do"
                  " k3s crictl exec $c sh -c 'iptables-save -t nat; ip6tables-save -t nat; nft list ruleset'; done; done",
                  *[f"${pkgs.conntrack-tools}/bin/conntrack -L -f {family} -p tcp --dport 443"
                    for family in ["ipv4", "ipv6"]],
              ]:
                  print(f"$ {cmd}\n{server.execute(f'{cmd} 2>&1')[1]}")

          for version in [4, 6]:
              if seen(version) != client[version]:
                  explain()
                  raise AssertionError(f"the pod saw another address than the watcher's {client[version]}")

          # The cluster policy masquerades the packets, which the probe must be able to tell.
          policy = """kubectl -n probe patch service lb-probe -p '{"spec":{"externalTrafficPolicy":"%s"}}'"""
          server.succeed(policy % "Cluster")
          for version in [4, 6]:
              retry(lambda _: seen(version) != client[version], timeout_seconds=120)
          server.succeed(policy % "Local")
          for version in [4, 6]:
              retry(lambda _: seen(version) == client[version], timeout_seconds=120)

      with subtest("One address opens only so many web connections and sends only so many STUN requests a second, and a blocked one does neither"):
          edge = ${builtins.toJSON nodes.server.suveraen.cluster.edge}
          # Beside the watcher's own address, with a count of its own.
          other = "${s3Address 1}"
          net6 = ipaddress.ip_network(f"{client[6]}/64", strict=False)

          def connect(source, version=4):
              host = published[version]
              return f"nc -z -w 2 -s {source} {host} 443"

          def ask_stun(source, version=4, flags="-t 2000"):
              return f"{stunclient} {flags} -p {stun_port} -L {source} {published[version]}"

          flood = watcher.succeed(
              f"seq 40 | xargs -P 40 -I{{}} sh -c {shlex.quote(connect(client[4]) + ' && echo open || echo closed')}"
          ).split()
          opened = flood.count("open")
          print(f"{opened} of {len(flood)} connections at once got through, at {edge['rate']}/s after {edge['burst']}")
          assert len(flood) == 40 and 0 < opened < len(flood), flood
          watcher.succeed(connect(other))
          watcher.succeed(connect(client[6], 6))
          # Counted by address, and an IPv6 one by its /64.
          server.succeed(f"nft list set inet edge new4 | grep -wF {client[4]}")
          server.succeed(f"nft list set inet edge new6 | grep -wF {net6.network_address}")
          server.fail(f"nft list set inet edge new6 | grep -wF {client[6]}")

          # Every STUN request counts, not a flow's first alone: these all come from one port. They wait 100 ms for
          # an answer, so the answered ones go faster.
          watcher.wait_until_succeeds(ask_stun(client[4]), timeout=30)
          stats = watcher.succeed(f"timeout --preserve-status -s INT 4 {ask_stun(client[4], flags='-c -i 0 -t 100')}")
          m = re.search(r"^(\d+) requests sent, (\d+) responses received", stats, re.MULTILINE)
          assert m, stats
          asked, answered = int(m[1]), int(m[2])
          print(f"{answered} of {asked} STUN requests from one port answered, at {edge['rate']}/s after {edge['burst']}")
          assert 0 < answered < asked, stats
          watcher.succeed(ask_stun(other))

          # Once the watcher's count has come back.
          watcher.wait_until_succeeds(connect(client[4]), timeout=30)
          server.succeed(f"suveraen-block {client[4]} 1m")
          server.succeed(f"nft list set inet edge blocked4 | grep -wF {client[4]} | grep -F 'timeout 1m'")
          watcher.fail(connect(client[4]))
          watcher.fail(ask_stun(client[4]))
          watcher.succeed(connect(other))
          watcher.succeed(ask_stun(other))
          server.succeed(f"nc -z -w 2 {published[4]} 443")
          # Blocked again, it takes the new duration.
          server.succeed(f"suveraen-block {client[4]} 2h")
          server.succeed(f"nft list set inet edge blocked4 | grep -wF {client[4]} | grep -F 'timeout 2h'")
          server.succeed(f"suveraen-block --remove {client[4]}")
          watcher.succeed(connect(client[4]))

          server.succeed(f"suveraen-block {client[6]} 1m")
          server.succeed(f"nft list set inet edge blocked6 | grep -F '{net6} '")
          watcher.fail(connect(client[6], 6))
          watcher.fail(ask_stun(client[6], 6))
          server.succeed(f"suveraen-block --remove {net6}")
          watcher.succeed(connect(client[6], 6))
          watcher.succeed(ask_stun(client[6], 6))

          server.succeed(f"suveraen-block 192.0.2.0/24 {edge['maxBlockHours']}h")
          server.succeed("suveraen-block --remove 192.0.2.0/24")
          for args in [
              f"192.0.2.0/24 {edge['maxBlockHours'] + 1}h",
              f"192.0.2.0/24 {edge['maxBlockHours'] * 60 + 1}m",
              f"{client[6]}/96 1h",
              "192.0.2.0/0 1h",
              "server 1h",
              "192.0.2.1 1w",
              "192.0.2.1",
          ]:
              server.fail(f"suveraen-block {args}")
          for family in ["4", "6"]:
              server.fail(f"nft list set inet edge blocked{family} | grep -F 'expires'")
          # Neither what the firewall dropped nor the blocks left the watcher's address in the kernel's log, nor did
          # what coturn answered in its own.
          server.fail(f"journalctl -k -o cat | grep -wF -e {client[4]} -e {client[6]}")
          server.fail(f"journalctl -u coturn -o cat | grep -wF -e {client[4]} -e {client[6]} -e {other}")

      with subtest("No namespace but Ceph's leaves the restricted Pod Security default, not even through Flux's own account"):
          # After the probes above, whose namespace the test labels privileged itself.
          server.succeed("kubectl apply -f ${../kubernetes/platform/policies/app/pod-security-labels.yaml}")
          flux = "--as=system:serviceaccount:flux-system:kustomize-controller"
          privileged = "kubectl label namespace member pod-security.kubernetes.io/enforce=privileged --dry-run=server"
          server.wait_until_fails(privileged)
          for cmd in [privileged, f"{privileged} {flux}"]:
              out = server.fail(f"{cmd} 2>&1")
              assert "pod-security-labels" in out, out
          server.succeed("kubectl label namespace member pod-security.kubernetes.io/enforce=restricted --dry-run=server")
          server.succeed("kubectl create namespace rook-ceph")
          for mode in ["enforce", "audit", "warn"]:
              server.succeed(f"kubectl label namespace rook-ceph pod-security.kubernetes.io/{mode}=privileged --dry-run=server {flux}")
              out = server.fail(f"kubectl label namespace rook-ceph pod-security.kubernetes.io/{mode}=baseline --dry-run=server 2>&1")
              assert "pod-security-labels" in out, out

      # Which hosts are whose, as Flux keeps the map.
      hostnames = (
          "kubectl -n flux-system create configmap hostnames --from-literal=example.test=alpha"
          " --from-literal=one.test=alpha-hello --from-literal=org.test=bravo --from-literal=idm.one.test=alpha-kanidm"
      )

      with subtest("A tenant's namespaces, names and hosts are its own, Gateways stay at the gateway, and so do certificates unless an app terminates TLS itself"):
          server.succeed(
              "kubectl apply -f ${standIns} && kubectl wait --for condition=established crd --all --timeout=120s"
              " && kubectl create namespace gateway && kubectl create namespace cert-manager"
              f" && {hostnames}"
          )
          server.succeed(
              "kubectl apply -f ${../kubernetes/platform/policies/app/tenant-namespaces.yaml}"
              " -f ${../kubernetes/platform/policies/app/tenant-names.yaml}"
              " -f ${../kubernetes/platform/policies/app/edge-objects.yaml}"
              " -f ${../kubernetes/platform/policies/app/hostnames.yaml}"
              " -f ${../kubernetes/platform/policies/app/postgres-clusters.yaml}"
          )

          def dry(obj, verb="create"):
              return f"echo {shlex.quote(json.dumps(obj))} | kubectl {verb} --dry-run=server -f -"

          def labelled(tenant):
              return {"suveraen/tenant": tenant} if tenant else {}

          def namespace(name, tenant=None, **labels):
              labels = {f"suveraen/{k}": v for k, v in labels.items()} | labelled(tenant)
              return {"apiVersion": "v1", "kind": "Namespace", "metadata": {"name": name, "labels": labels}}

          def flux_system(kind, name, tenant):
              obj = {"metadata": {"name": name, "namespace": "flux-system", "labels": labelled(tenant)}}
              if kind == "Secret":
                  return obj | {"apiVersion": "v1", "kind": kind}
              spec = {"interval": "1h", "path": "./x", "prune": True, "sourceRef": {"kind": "GitRepository", "name": "x"}}
              return obj | {"apiVersion": "kustomize.toolkit.fluxcd.io/v1", "kind": kind, "spec": spec}

          # A listener for HTTPRoutes terminates TLS; one for TLSRoutes passes it through to the app.
          def gateway(tenant, host, admits, namespace="gateway", source="Selector", kind="HTTPRoute"):
              terminate = kind == "HTTPRoute"
              return {
                  "apiVersion": "gateway.networking.k8s.io/v1",
                  "kind": "Gateway",
                  "metadata": {"name": "probe", "namespace": namespace, "labels": labelled(tenant)},
                  "spec": {
                      "gatewayClassName": "traefik",
                      "listeners": [
                          {
                              "name": "https" if terminate else "tls",
                              "protocol": "HTTPS" if terminate else "TLS",
                              "port": 8443,
                              "hostname": host,
                              "tls": (
                                  {"mode": "Terminate", "certificateRefs": [{"name": "probe-tls"}]} if terminate
                                  else {"mode": "Passthrough"}
                              ),
                              "allowedRoutes": {
                                  "kinds": [{"kind": kind}],
                                  "namespaces": {
                                      "from": source,
                                      "selector": {"matchLabels": {"kubernetes.io/metadata.name": admits}},
                                  },
                              },
                          }
                      ],
                  },
              }

          def route(namespace, host, kind="HTTPRoute"):
              section = "https" if kind == "HTTPRoute" else "tls"
              return {
                  "apiVersion": "gateway.networking.k8s.io/v1",
                  "kind": kind,
                  "metadata": {"name": "probe", "namespace": namespace},
                  "spec": {
                      "parentRefs": [{"name": "probe", "namespace": "gateway", "sectionName": section}],
                      "hostnames": [host],
                      "rules": [{"backendRefs": [{"name": "hello", "port": 9898}]}],
                  },
              }

          def certificate(tenant, namespace="gateway", **spec):
              return {
                  "apiVersion": "cert-manager.io/v1",
                  "kind": "Certificate",
                  "metadata": {"name": "probe", "namespace": namespace, "labels": labelled(tenant)},
                  "spec": {"secretName": "probe-tls", "issuerRef": {"kind": "ClusterIssuer", "name": "public"}} | spec,
              }

          # A namespace named <tenant>-<app> carries that tenant's label from creation, and only such a namespace does.
          refused(dry(namespace("alpha-x", tier="app")), "tenant-namespaces")
          for name in ["alpha-hello", "alpha-web", "bravo-hello"]:
              server.succeed(
                  f"echo {shlex.quote(json.dumps(namespace(name, name[:5], tier='app', app=name[6:])))} | kubectl create -f -"
              )
          passthrough = namespace("alpha-kanidm", "alpha", tier="app", app="kanidm", passthrough="true")
          server.succeed(f"echo {shlex.quote(json.dumps(passthrough))} | kubectl create -f -")
          refused(dry(namespace("alpha-y", "bravo", tier="app")), "tenant-namespaces")
          refused(dry(namespace("misc", "alpha", tier="app")), "tenant-namespaces")
          refused(dry(namespace("alpha-z", "alpha", tier="platform")), "tenant-namespaces")
          refused(dry(namespace("alpha-p", "alpha", tier="app", app="p", publish="true")), "tenant-namespaces")
          refused(dry(namespace("alpha-q", "alpha", tier="app")), "tenant-namespaces")
          refused(dry(namespace("alpha-q", "alpha", tier="app", app="web")), "tenant-namespaces")
          refused(dry(namespace("alpha-q", "alpha", tier="app", app="q", passthrough="yes")), "tenant-namespaces")
          refused("kubectl label namespace alpha-kanidm suveraen/passthrough=yes --overwrite --dry-run=server", "tenant-namespaces")
          refused("kubectl label namespace bravo-hello suveraen/tenant=alpha --overwrite --dry-run=server", "tenant-namespaces")
          refused("kubectl label namespace bravo-hello suveraen/tenant- --dry-run=server", "tenant-namespaces")
          refused(dry(namespace("local-path", tier="platform")), "tenant-namespaces")
          server.succeed(dry(namespace("cert-manager"), "apply"))

          # tenant-<id> in flux-system is that tenant's, and its label goes on nothing else there.
          refused(dry(flux_system("Secret", "tenant-zzzzz", None)), "tenant-names")
          refused(dry(flux_system("Secret", "tenant-zzzzz", "alpha")), "tenant-names")
          refused(dry(flux_system("Secret", "alpha-hello", "alpha")), "tenant-names")
          refused(dry(flux_system("Kustomization", "tenant-zzzzz", None)), "tenant-names")
          refused(dry(flux_system("Kustomization", "reloader", "alpha")), "tenant-names")
          server.succeed(dry(flux_system("Secret", "tenant-alpha", "alpha")))
          server.succeed(dry(flux_system("Kustomization", "tenant-alpha", "alpha")))
          server.succeed(dry(flux_system("Kustomization", "alpha-hello-edge-hello", "alpha")))
          server.succeed(dry(flux_system("Kustomization", "reloader", None)))

          # Gateways and certificates only at the gateway, ClusterIssuers only from the platform; no ReferenceGrants or
          # Issuers.
          refused(dry(gateway("alpha", "hello.example.test", "alpha-hello", namespace="alpha-hello")), "edge-objects")
          refused(dry(certificate("alpha", "alpha-hello", dnsNames=["hello.example.test"])), "edge-objects")

          def request(namespace):
              return {
                  "apiVersion": "cert-manager.io/v1",
                  "kind": "CertificateRequest",
                  "metadata": {"name": "probe", "namespace": namespace},
                  "spec": {"request": "eA==", "issuerRef": {"kind": "ClusterIssuer", "name": "public"}},
              }

          def cluster_issuer(tenant):
              return {
                  "apiVersion": "cert-manager.io/v1",
                  "kind": "ClusterIssuer",
                  "metadata": {"name": "probe", "labels": labelled(tenant)},
                  "spec": {"selfSigned": {}},
              }

          refused(dry(request("alpha-hello")), "edge-objects")
          refused(dry(request("cert-manager")), "edge-objects")
          server.succeed(dry(request("gateway")))

          def order(namespace, kind="Order"):
              return {
                  "apiVersion": "acme.cert-manager.io/v1",
                  "kind": kind,
                  "metadata": {"name": "probe", "namespace": namespace},
                  "spec": {"request": "eA==", "issuerRef": {"kind": "ClusterIssuer", "name": "public"}},
              }

          for kind in ["Order", "Challenge"]:
              refused(dry(order("alpha-hello", kind)), "edge-objects")
              refused(dry(order("cert-manager", kind)), "edge-objects")
              server.succeed(dry(order("gateway", kind)))
          refused(dry(cluster_issuer("alpha")), "edge-objects")
          server.succeed(dry(cluster_issuer(None)))
          refused(
              dry({"apiVersion": "cert-manager.io/v1", "kind": "Issuer", "metadata": {"name": "probe", "namespace": "alpha-hello"},
                   "spec": {"selfSigned": {}}}),
              "edge-objects",
          )
          refused(
              dry({"apiVersion": "gateway.networking.k8s.io/v1", "kind": "ReferenceGrant",
                   "metadata": {"name": "probe", "namespace": "alpha-hello"},
                   "spec": {"from": [{"group": "gateway.networking.k8s.io", "kind": "HTTPRoute", "namespace": "bravo-hello"}],
                            "to": [{"group": "", "kind": "Service"}]}}),
              "edge-objects",
          )
          refused(dry(certificate(None, "cert-manager", isCA=True, commonName="test CA")), "edge-objects")

          # Where the platform allows a private CA, a self-signed or CA Issuer signs the namespace's own internal names,
          # which the hostname map doesn't judge; ACME Issuers and ClusterIssuers don't sign there, nor Issuers elsewhere.
          server.succeed("kubectl create namespace private && kubectl label namespace private suveraen/private-ca=true")

          def issuer(namespace, **spec):
              meta = {"name": "probe", "namespace": namespace}
              return {"apiVersion": "cert-manager.io/v1", "kind": "Issuer", "metadata": meta, "spec": spec}

          own = {"group": "cert-manager.io", "kind": "Issuer", "name": "probe"}
          server.succeed(dry(issuer("private", selfSigned={})))
          server.succeed(dry(issuer("private", ca={"secretName": "probe-ca"})))
          server.succeed(dry(certificate(None, "private", commonName="barman-cloud-client", issuerRef=own)))
          server.succeed(dry(certificate(None, "private", dnsNames=["barman-cloud"], issuerRef=own)))
          server.succeed(dry(request("private") | {"spec": {"request": "eA==", "issuerRef": own}}))
          acme = {"server": "https://acme.test/dir", "privateKeySecretRef": {"name": "probe"}}
          refused(dry(issuer("private", acme=acme)), "edge-objects")
          # It names no host, so the hostname map can't refuse it as well.
          refused(dry(certificate(None, "private")), "edge-objects")
          refused(dry(certificate("alpha", dnsNames=["hello.example.test"], issuerRef=own)), "edge-objects")
          refused(dry(certificate("alpha", "alpha-hello", dnsNames=["hello.example.test"], issuerRef=own)), "edge-objects")
          refused(dry(namespace("alpha-ca", "alpha", tier="app", app="ca", **{"private-ca": "true"})), "tenant-namespaces")

          # A tenant's PostgreSQL takes no restore or new generation while it runs; resizing it is fine.
          cluster = {
              "apiVersion": "postgresql.cnpg.io/v1",
              "kind": "Cluster",
              "metadata": {"name": "postgres", "namespace": "alpha-web"},
              "spec": {
                  "instances": 1,
                  "bootstrap": {"initdb": {"database": "app", "owner": "app"}},
                  "plugins": [{"name": "barman-cloud.cloudnative-pg.io", "isWALArchiver": True,
                               "parameters": {"barmanObjectName": "postgres", "serverName": "postgres-g1"}}],
              },
          }
          server.succeed(f"echo {shlex.quote(json.dumps(cluster))} | kubectl create -f -")
          patch = "kubectl -n alpha-web patch cluster postgres --dry-run=server --type merge -p"
          server.succeed(f"""{patch} '{{"spec":{{"instances":2}}}}'""")
          refused(f"""{patch} '{{"spec":{{"bootstrap":{{"recovery":{{"source":"origin"}}}}}}}}'""", "postgres-clusters")
          refused(f"""{patch} '{{"spec":{{"externalClusters":[{{"name":"origin"}}]}}}}'""", "postgres-clusters")
          refused(
              "kubectl -n alpha-web patch cluster postgres --dry-run=server --type json"
              """ -p '[{"op":"replace","path":"/spec/plugins/0/parameters/serverName","value":"postgres-g2"}]'""",
              "postgres-clusters",
          )
          server.succeed("kubectl -n alpha-web delete cluster postgres")

          # Each host belongs to whom the longest matching entry of the hostname map names: a tenant, or one namespace.
          refused(dry(gateway("bravo", "hello.example.test", "bravo-hello")), "hostnames")
          server.succeed(dry(gateway("bravo", "hello.org.test", "bravo-hello")))
          server.succeed(dry(gateway("alpha", "hello.example.test", "alpha-hello")))
          server.succeed(dry(gateway("alpha", "one.test", "alpha-hello")))
          for obj in [
              gateway("alpha", "hello.org.test", "alpha-hello"),
              gateway("alpha", "hello.example.test", "bravo-hello"),
              gateway("alpha", "*.example.test", "alpha-hello"),
              gateway(None, "hello.example.test", "alpha-hello"),
              gateway("bravo", "evilorg.test", "bravo-hello"),
              gateway("alpha", "hello.example.test", "alpha-hello", source="All"),
              gateway("alpha", "one.test", "alpha-web"),
              route("bravo-hello", "hello.example.test"),
              route("alpha-web", "one.test"),
              certificate("alpha", dnsNames=["hello.org.test"]),
              certificate("alpha", dnsNames=["*.example.test"]),
              certificate("alpha", commonName="hello.org.test"),
              certificate("alpha", dnsNames=["hello.example.test"], commonName="hello.org.test"),
              certificate("alpha", dnsNames=["hello.example.test"], uris=["https://hello.org.test/"]),
              certificate("alpha", dnsNames=["hello.example.test"], ipAddresses=["192.0.2.1"]),
          ]:
              refused(dry(obj), "hostnames")
          for obj in [
              route("bravo-hello", "hello.org.test"),
              route("alpha-hello", "one.test"),
              certificate("bravo", dnsNames=["hello.org.test"]),
              certificate("alpha", dnsNames=["one.test", "hello.example.test"], commonName="one.test"),
          ]:
              server.succeed(dry(obj))

          # An app that terminates TLS itself, in a namespace the platform labels passthrough, holds the certificate for
          # its one host, which the map gives to that namespace or its tenant, and cert-manager works on it there. Its
          # route and the listener passing TLS through to it follow the map like any other.
          idm = "idm.one.test"
          server.wait_until_succeeds(dry(certificate("alpha", "alpha-kanidm", dnsNames=[idm])))
          for obj in [route("alpha-kanidm", idm, "TLSRoute"), gateway("alpha", idm, "alpha-kanidm", kind="TLSRoute")]:
              server.succeed(dry(obj))
          # Its requests, Orders and Challenges come from cert-manager's controller alone, whatever rights another
          # account holds. The stand-ins grant the controller none, so here it acts with a cluster admin's.
          cert_manager = "create --as=system:serviceaccount:cert-manager:cert-manager --as-group=system:masters"
          def made(namespace):
              return [request(namespace), order(namespace), order(namespace, "Challenge")]

          for there, unlabelled in zip(made("alpha-kanidm"), made("alpha-hello")):
              server.succeed(dry(there, cert_manager))
              refused(dry(there), "edge-objects")
              refused(dry(unlabelled, cert_manager), "edge-objects")
          for obj, policy in [
              (certificate("alpha", "alpha-hello", dnsNames=["one.test"]), "edge-objects"),
              (certificate("alpha", "alpha-kanidm", dnsNames=[idm], issuerRef=own), "edge-objects"),
              (certificate("alpha", "alpha-kanidm", dnsNames=[idm, "idm.example.test"]), "edge-objects"),
              (certificate("alpha", "alpha-kanidm"), "edge-objects"),
              (certificate("alpha", "alpha-kanidm", dnsNames=["idm.org.test"]), "hostnames"),
              (gateway("alpha", idm, "alpha-kanidm", namespace="alpha-kanidm", kind="TLSRoute"), "edge-objects"),
              (gateway("alpha", idm, "alpha-hello", kind="TLSRoute"), "hostnames"),
              (route("alpha-hello", idm, "TLSRoute"), "hostnames"),
              (route("bravo-hello", idm, "TLSRoute"), "hostnames"),
          ]:
              refused(dry(obj), policy)
          # Another namespace of the tenant, labelled so, gets a certificate only for a host the map gives it.
          server.succeed("kubectl label namespace alpha-hello suveraen/passthrough=true")
          server.wait_until_succeeds(dry(certificate("alpha", "alpha-hello", dnsNames=["one.test"])))
          refused(dry(certificate("alpha", "alpha-hello", dnsNames=[idm])), "hostnames")
          server.succeed("kubectl label namespace alpha-hello suveraen/passthrough-")
          refused(dry(certificate("alpha", "alpha-hello", dnsNames=["one.test"])), "edge-objects")

          server.succeed("""kubectl -n flux-system patch configmap hostnames --type merge -p '{"data":{"hello.org.test":"alpha"}}'""")
          refused(dry(gateway("bravo", "hello.org.test", "bravo-hello")), "hostnames")
          server.succeed("kubectl -n flux-system delete configmap hostnames")
          refused(dry(gateway("alpha", "hello.example.test", "alpha-hello")), "hostnames")
          # As Flux keeps it, for what comes after.
          server.succeed(hostnames)
          # Labelled as the tenant's Kanidm, which nothing here runs, it would go on being found unchecked.
          server.succeed("kubectl delete namespace alpha-kanidm --timeout=120s")

      with subtest("The platform's pods run ahead of tenants', whose pods can't ask for its priority or Ceph's"):
          server.succeed("kubectl get priorityclass tenant -o jsonpath='{.globalDefault}' | grep -x true")
          classes = server.succeed("kubectl -n flux-system get pods -o jsonpath='{.items[*].spec.priorityClassName}'").split()
          assert classes and set(classes) == {"platform"}, classes
          server.succeed("kubectl apply -f ${../kubernetes/platform/policies/app/tenant-priority.yaml}")
          refused(dry(pod("alpha-hello", "platform")), "tenant-priority")
          refused(dry(pod("alpha-hello", "system-node-critical")), "tenant-priority")
          out = server.succeed(f"{dry(pod('alpha-hello'))} -o jsonpath='{{.spec.priorityClassName}}'")
          assert out.strip() == "tenant", out
          server.succeed(dry(pod("member", "platform")))

      with subtest("Only the platform's backup jobs and an app's proxy reach out of a tenant's namespace, never its apps' charts"):
          server.succeed(
              "kubectl apply -f ${../kubernetes/platform/policies/app/egress-labels.yaml}"
              " && kubectl -n alpha-hello create rolebinding flux-deployer --clusterrole=flux-app"
              " --serviceaccount=alpha-hello:flux-deployer"
          )

          def labelled_pod(namespace, labels, name="probe"):
              obj = pod(namespace)
              obj["metadata"] |= {"name": name, "labels": labels}
              return obj

          def template(kind, labels, name="probe"):
              spec = {"metadata": {"labels": labels}, "spec": pod("alpha-hello")["spec"] | {"restartPolicy": "Never"}}
              obj = {"metadata": {"name": name, "namespace": "alpha-hello"}}
              if kind in ["Deployment", "ReplicaSet"]:
                  spec["spec"]["restartPolicy"] = "Always"
                  return obj | {"apiVersion": "apps/v1", "kind": kind, "spec": {
                      "selector": {"matchLabels": labels}, "template": spec}}
              if kind == "Job":
                  return obj | {"apiVersion": "batch/v1", "kind": kind, "spec": {"template": spec}}
              return obj | {"apiVersion": "batch/v1", "kind": kind, "spec": {
                  "schedule": "0 0 * * *", "jobTemplate": {"spec": {"template": spec}}}}

          def by(account):
              return f"--as=system:serviceaccount:{account}"

          deployer = by("alpha-hello:flux-deployer")
          for label in ["suveraen/egress", "suveraen/object-store"]:
              labels = {label: "x"}
              refused(f"{dry(labelled_pod('alpha-hello', labels))} {deployer}", "egress-labels")
              for kind in ["Deployment", "Job", "CronJob"]:
                  refused(f"{dry(template(kind, labels))} {deployer}", "egress-labels")
              # Jobs' pods, and the jobs Flux applies from the repository and CronJobs make.
              server.succeed(f"{dry(labelled_pod('alpha-hello', labels))} {by('kube-system:job-controller')}")
              server.succeed(f"{dry(template('Job', labels))} {by('flux-system:kustomize-controller')}")
              server.succeed(f"{dry(template('Job', labels))} {by('kube-system:cronjob-controller')}")
              server.succeed(f"{dry(template('CronJob', labels))} {by('flux-system:kustomize-controller')}")
              # Outside tenants' namespaces nothing opens a way out for them.
              server.succeed(dry(labelled_pod("member", labels)))
          for kind in ["Deployment", "Job", "CronJob"]:
              server.succeed(f"{dry(template(kind, {'app': 'probe'}))} {deployer}")
          # Nor may they change what a pod or job that carries one runs, or the keys its copies go with, or delete a
          # volume that is copied off-site.
          mover = labelled_pod("alpha-hello", {"suveraen/egress": "internet"})
          server.succeed(f"echo {shlex.quote(json.dumps(mover))} | kubectl create -f - {by('kube-system:job-controller')}")
          # To another image, by digest as pinned-images holds every image to.
          another = busybox.split("@")[0] + "@sha256:" + "0" * 64
          refused(f"kubectl -n alpha-hello set image pod/probe probe={another} {deployer}", "egress-labels")
          refused(f"kubectl -n alpha-hello label pod probe suveraen/egress- {deployer}", "egress-labels")
          # Nor relabel it, which would take a pod from what owns it, and leave it running for good.
          refused(f"kubectl -n alpha-hello label pod probe probe=x --dry-run=server {deployer}", "egress-labels")
          server.succeed(f"kubectl -n alpha-hello annotate pod probe probe=x {deployer}")
          server.succeed("kubectl -n alpha-hello delete pod probe --wait=false")
          # An app's proxy (components/egress): Flux alone makes its Deployment, the deployment controller its
          # ReplicaSets and the ReplicaSet controller their pods, and the app's charts change nothing of what it runs,
          # nor tell Flux to leave it as it is. The controllers make its pod as the cluster names them. Its objects have
          # a name of their own, as the mover's pod may still be on its way out.
          proxied = {"suveraen/egress": "internet", "app": "proxy"}
          proxy = template("Deployment", proxied, "proxy")
          proxy_set = template("ReplicaSet", proxied, "proxy")
          proxy_pod = labelled_pod("alpha-hello", proxied, "proxy")
          flux = by("flux-system:kustomize-controller")
          server.succeed(f"{dry(proxy)} {flux}")
          refused(f"{dry(proxy_set)} {flux}", "egress-labels")
          server.succeed(f"{dry(proxy_set)} {by('kube-system:deployment-controller')}")
          refused(f"{dry(proxy_pod)} {flux}", "egress-labels")
          server.succeed(f"{dry(proxy_pod)} {by('kube-system:replicaset-controller')}")
          server.succeed(f"echo {shlex.quote(json.dumps(proxy))} | kubectl create -f - {flux}")
          server.wait_until_succeeds("kubectl -n alpha-hello get pods -l app=proxy -o name | grep -q .", timeout=120)
          args = json.dumps([{"op": "add", "path": "/spec/template/spec/containers/0/args", "value": ["x"]}])
          patch = "kubectl -n alpha-hello patch deployment proxy --dry-run=server"
          refused(f"{patch} --type=json -p {shlex.quote(args)} {deployer}", "egress-labels")
          refused(f"{patch} -p '{{\"spec\":{{\"replicas\":2}}}}' {deployer}", "egress-labels")
          refused(
              f"kubectl -n alpha-hello annotate deployment proxy kustomize.toolkit.fluxcd.io/reconcile=disabled"
              f" --dry-run=server {deployer}",
              "egress-labels",
          )
          refused(
              f"kubectl -n alpha-hello label pod -l app=proxy app=kept --overwrite --dry-run=server {deployer}",
              "egress-labels",
          )
          server.succeed(f"kubectl -n alpha-hello annotate deployment proxy probe=x --dry-run=server {deployer}")
          server.succeed("kubectl -n alpha-hello delete deployment proxy")
          # Nor does Flux give the label to a Deployment the charts made, whose containers its apply would keep.
          planted = template("Deployment", {"app": "planted"}, "planted")
          planted["spec"]["replicas"] = 0
          server.succeed(f"echo {shlex.quote(json.dumps(planted))} | kubectl create -f - {deployer}")
          opening = json.dumps({"spec": {"template": {"metadata": {"labels": {"suveraen/egress": "internet"}}}}})
          refused(
              f"kubectl -n alpha-hello patch deployment planted --dry-run=server -p {shlex.quote(opening)} {flux}",
              "egress-labels",
          )
          server.succeed("kubectl -n alpha-hello delete deployment planted")
          # A CronJob's spec holds what its jobs run, such as the script that checks an app's copies.
          check = template("CronJob", {"suveraen/egress": "internet"})
          server.succeed(
              f"echo {shlex.quote(json.dumps(check))} | kubectl create -f - {by('flux-system:kustomize-controller')}"
          )
          command = json.dumps([
              {"op": "add", "path": "/spec/jobTemplate/spec/template/spec/containers/0/command", "value": ["sh"]}
          ])
          refused(
              f"kubectl -n alpha-hello patch cronjob probe --type=json -p {shlex.quote(command)} {deployer}",
              "egress-labels",
          )
          server.succeed("kubectl -n alpha-hello delete cronjob probe")
          server.succeed(
              "kubectl apply -f ${../kubernetes/platform/policies/app/backup-keys.yaml}"
              " -f ${../kubernetes/platform/policies/app/backup-volumes.yaml}"
              " && kubectl -n alpha-hello create secret generic offsite-1 --from-literal=RESTIC_REPOSITORY=s3:x"
          )
          refused(f"kubectl -n alpha-hello delete secret offsite-1 --dry-run=server {deployer}", "backup-keys")
          refused(
              f"kubectl -n alpha-hello patch secret offsite-1 -p '{{\"stringData\":{{\"RESTIC_REPOSITORY\":\"s3:y\"}}}}' {deployer}",
              "backup-keys",
          )
          refused(f"kubectl -n alpha-hello create secret generic offsite-2 --dry-run=server {deployer}", "backup-keys")
          server.succeed(f"kubectl -n alpha-hello create secret generic other --dry-run=server {deployer}")
          # Deleting the namespace takes its Secrets, the keys among them, as one collection.
          server.succeed(
              "kubectl delete --raw '/api/v1/namespaces/alpha-hello/secrets?dryRun=All'"
              f" {by('kube-system:namespace-controller')} >/dev/null"
          )
          volume = {
              "apiVersion": "v1",
              "kind": "PersistentVolumeClaim",
              "metadata": {"name": "data", "namespace": "alpha-hello", "labels": {"suveraen/backup": "volsync"}},
              "spec": {"accessModes": ["ReadWriteOnce"], "resources": {"requests": {"storage": "1Gi"}}},
          }
          # Nor make one, which the servers' checks would expect copies of.
          refused(f"{dry(volume)} {deployer}", "backup-volumes")
          server.succeed(f"{dry(volume)} {by('flux-system:kustomize-controller')}")
          plain = volume | {"metadata": {"name": "plain", "namespace": "alpha-hello"}}
          server.succeed(f"{dry(plain)} {deployer}")
          server.succeed(f"echo {shlex.quote(json.dumps(volume))} | kubectl create -f -")
          server.succeed(f"echo {shlex.quote(json.dumps(plain))} | kubectl create -f -")
          refused(f"kubectl -n alpha-hello delete pvc data --dry-run=server {deployer}", "backup-volumes")
          refused(f"kubectl -n alpha-hello label pvc data suveraen/backup- {deployer}", "backup-volumes")
          refused(f"kubectl -n alpha-hello label pvc plain suveraen/backup=volsync {deployer}", "backup-volumes")
          server.succeed(f"kubectl -n alpha-hello annotate pvc data probe=x {deployer}")
          server.succeed("kubectl -n alpha-hello delete pvc/data pvc/plain secret/offsite-1")

      with subtest("Clocks follow NTS servers"):
          for node in [server, watcher]:
              node.succeed("systemctl is-active chronyd")
              node.succeed(
                  "conf=$(systemctl show chronyd -p ExecStart --value | grep -o '/nix/store/[^ ;]*chrony.conf')"
                  " && grep -Eq '^server .* nts$' $conf && ! grep '^server ' $conf | grep -vq ' nts$'"
              )

      with subtest("The server's metrics read the clock from chrony itself, synchronised and then not"):
          tracked = "/run/suveraen-metrics-textfiles/chrony.prom"

          # What the writer reads of chrony now.
          def tracking():
              server.succeed("systemctl start suveraen-metrics-textfile-chrony")
              return dict(line.split() for line in server.succeed(f"grep -v '^#' {tracked}").splitlines())

          # The test's VMs reach no time server.
          assert tracking()["chrony_tracking_leap_status"] == "3", tracking()
          # As if a source had set the clock just now.
          server.succeed("chronyc local stratum 10")
          server.wait_until_succeeds("chronyc -c tracking | grep -q ',Normal$'")
          found = tracking()
          now = int(server.succeed("date +%s"))
          assert found["chrony_tracking_leap_status"] == "0", found
          assert abs(now - float(found["chrony_tracking_reference_timestamp_seconds"])) < 120, (now, found)
          server.succeed("chronyc local off")
          assert tracking()["chrony_tracking_leap_status"] == "3", tracking()

      with subtest("The server's metrics stay on loopback behind a password, and its daemons reach nothing else"):
          password = "/var/lib/suveraen-metrics/password"
          server.succeed(f"test $(stat -c %a {password}) = 600 && test $(stat -c %a $(dirname {password})) = 700")
          ports = {"victoriametrics": 8428, "vmalert": 8880, "prometheus-node-exporter": 9100}
          for unit, port in ports.items():
              server.wait_for_unit(f"{unit}.service")
              deny = server.succeed(f"systemctl show {unit} -p IPAddressDeny --value").split()
              assert {"0.0.0.0/0", "::/0"} <= set(deny), (unit, deny)
              allow = server.succeed(f"systemctl show {unit} -p IPAddressAllow --value").split()
              assert allow and all(ipaddress.ip_network(a).is_loopback for a in allow), (unit, allow)
              listening = server.succeed(f"ss -Hltn sport = :{port}").split("\n")
              assert [line.split()[3] for line in listening if line] == [f"127.0.0.1:{port}"], (unit, listening)
              # What no other test measures: how much of the server's memory each takes.
              print(unit, server.succeed(f"ps -o rss= -p $(systemctl show -p MainPID --value {unit})").strip(), "KiB resident")
          for url in [
              "http://127.0.0.1:8428/api/v1/query?query=up", "http://127.0.0.1:8428/vmui/", "http://127.0.0.1:8880/api/v1/rules",
              "http://127.0.0.1:9100/metrics",
          ]:
              server.succeed(f"test $(curl -s -o /dev/null -w '%{{http_code}}' {url}) = 401")
          server.succeed(
              "test $(curl -s -o /dev/null -w '%{http_code}' --data-binary 'forged 1' http://127.0.0.1:8428/api/v1/import/prometheus) = 401"
          )
          # With the password, the node's own metrics are there.
          server.wait_until_succeeds(
              f"curl -fsS -u metrics:$(cat {password}) http://127.0.0.1:8428/api/v1/query --data-urlencode 'query=up{{job=\"node\"}}'"
              " | jq -e '.data.result | length == 1 and .[0].value[1] == \"1\"'",
              timeout=300,
          )
          # Once the rules are evaluated, none fires but the Watchdog: nothing they find is late from the start, but for
          # image pulls failing while the pods that wait on a pull are Flux's controllers alone. That stands from then on,
          # so the checks find it from their first run, and still late in every run after.
          server.wait_until_succeeds(
              "suveraen-metrics check | jq -e 'any(.rules[]; .name == \"Watchdog\" and any(.alerts[]; .state == \"firing\"))'",
              timeout=180,
          )

          def firing_but_for_flux(_):
              checked = json.loads(server.succeed("suveraen-metrics check"))["rules"]
              assert all(r["health"] == "ok" for r in checked), checked
              fired = {(r["name"], a["annotations"].get("key")) for r in checked for a in r["alerts"] if a["state"] == "firing"}
              assert fired <= {("Watchdog", None), ("image pulls failing", None)}, checked
              return ("image pulls failing", None) in fired and pulling() == flux_controllers() != []

          retry(firing_but_for_flux, timeout_seconds=600)

      with subtest("The metrics account reads node metrics and nothing else"):
          reader = "--as=system:serviceaccount:kube-system:metrics"
          rules = rules_of("kube-system:metrics", "default")
          assert rules == [([""], ["nodes/metrics"], [], ["get"])], rules
          for denied in [
              "get nodes --subresource=proxy",
              "get nodes --subresource=stats",
              "get nodes --subresource=log",
              "create pods --subresource=exec -n default",
              "list pods -A",
              "list secrets -A",
          ]:
              server.fail(f"kubectl auth can-i {denied} {reader}")
          server.succeed(f"kubectl auth can-i get nodes --subresource=metrics {reader}")
          # As the store asks the kubelet, with the token and the CA it was given, which no one else may read.
          token_file = "${nodes.server.suveraen.metrics.credentials.kubelet-token.file}"
          ca_file = "${nodes.server.suveraen.metrics.credentials.kubelet-ca.file}"
          server.wait_until_succeeds(f"test -s {token_file} && test -s {ca_file}", timeout=300)
          status, said = server.execute(f"setpriv --reuid=nobody --regid=nogroup --clear-groups cat {token_file} 2>&1")
          assert status != 0 and "Permission denied" in said, status
          kubelet = (
              f"curl -s -o /dev/null -w '%{{http_code}}' --cacert {ca_file}"
              f" -H \"Authorization: Bearer $(cat {token_file})\" https://127.0.0.1:10250"
          )
          assert server.succeed(f"{kubelet}/pods") == "403"
          assert server.succeed(f"{kubelet}/metrics/resource") == "200"

          def stored(query):
              return json.loads(server.succeed(
                  f"curl -fsS -u metrics:$(cat {password}) http://127.0.0.1:8428/api/v1/query"
                  f" --data-urlencode {shlex.quote('query=' + query)}"
              ))["data"]["result"]

          jobs = ${builtins.toJSON (builtins.attrNames nodes.server.suveraen.metrics.jobs)}
          retry(lambda _: sorted(r["metric"]["job"] for r in stored("up == 1")) == jobs, timeout_seconds=300)
          # The pods' CPU and I/O stalls only as their namespaces' sums, which the platform's pods give here.
          aggregated = ["namespace:pod_cpu_usage_seconds:rate_sum", "namespace:container_pressure_io_stalled_seconds:rate_avg"]
          for family in aggregated:
              retry(lambda _, f=family: any(r["metric"].get("namespace") == "kube-system" for r in stored(f)), timeout_seconds=300)
          assert stored('{__name__=~"pod_cpu_usage_seconds_total|container_pressure_io_stalled_seconds_total"}') == []
          # Nothing that names cgroups, images or the machine.
          named = {label for r in stored('{job=~"kubelet|cadvisor|resource"}') for label in r["metric"]}
          assert not named & {"id", "image", "name", "uid", "boot_id", "machine_id", "system_uuid"}, named

      with subtest("ntfy only takes messages from known publishers"):
          server.succeed("test $(curl -s -o /dev/null -w '%{http_code}' -d spam http://alerts.test/ops) = 403")
          server.succeed("test $(curl -s -o /dev/null -w '%{http_code}' ${phone} -d spam http://alerts.test/ops) = 403")
          server.fail("curl -fsS 'http://alerts.test/ops/json?poll=1'")

      with subtest("ntfy's account API and stats are closed"):
          for p in ["/v1/account", "/v1/account/token", "/v1/stats"]:
              server.succeed(f"test $(curl -s -o /dev/null -w '%{{http_code}}' ${phone} http://alerts.test{p}) = 404")

      with subtest("A failing check on the server reaches the phone"):
          # The VM boots from a disk image of the test's, without the pool, so it runs none of the pool's checks.
          for unit in ["zfs-health", "zfs-scrub", "sanoid"]:
              server.fail(f"systemctl cat {unit}.service")
          server.succeed("systemd-run --unit=failing-check -p OnFailure=alert@failing-check.service.service false")
          server.wait_until_succeeds("${ops} | grep 'server: failing-check.service failed'")
          server.succeed("systemctl reset-failed failing-check")

      with subtest("Long alerts arrive as plain text, not as an attachment"):
          server.succeed("suveraen-alert big \"$(head -c 20000 /dev/zero | tr '\\0' x)\"")
          server.wait_until_succeeds(
              "${ops} | jq -e 'select(.title == \"server: big\") | (has(\"attachment\") | not) and (.message | length) <= 3800'"
          )

      with subtest("A host running an old configuration, or a release that locks an old nixpkgs, says so"):
          server.succeed("systemctl start release-age.service")
          server.fail("${ops} | grep -F 'server: stale'")
          # The test's release locks no inputs: as if it locked a nixpkgs that old.
          server.succeed(
              "echo '{\"nixpkgs\": '$(( $(date +%s) - ${staleDays} * 86400 ))'}' > /var/lib/suveraen-upgrade/inputs.json"
          )
          server.succeed("systemctl start release-age.service")
          old_inputs = "${ops} | jq -r 'select(.title == \"server: stale inputs\") | .message'"
          server.wait_until_succeeds(f"{old_inputs} | grep -F 'The release this host runs locks nixpkgs from '")
          server.succeed(f"{old_inputs} | grep -F 'Check update.yml, or move to the next NixOS release.'")
          server.succeed(
              "echo $(( $(date +%s) - ${staleDays} * 86400 )) > /var/lib/suveraen-upgrade/lastmodified"
          )
          server.succeed("systemctl start release-age.service")
          server.wait_until_succeeds("${ops} | grep -F 'server: stale configuration'")
          # What an old configuration locks is as old, which doesn't alert again.
          assert len(server.succeed(old_inputs).splitlines()) == 1

      def at(when):
          return server.succeed(f"date -u -d '{when}' +%FT%TZ").strip()

      def set_status(kind, ns, name, value, *flags):
          patch = shlex.quote(json.dumps([{"op": "add", "path": "/status", "value": value}]))
          server.succeed(f"kubectl -n {ns} patch {kind} {name} {' '.join(flags)} --type json -p {patch}")

      def create(obj):
          server.succeed(f"echo {shlex.quote(json.dumps(obj))} | kubectl create -f -")

      with subtest("The servers' checks read the backups', Ceph's, Flux's, the certificates' and the Gateways' status and nothing else"):
          server.succeed("systemctl start host-checks")
          server.succeed("systemctl show host-checks -p DynamicUser --value | grep -x yes")
          checker = "--as=system:serviceaccount:kube-system:host-checks"
          rules = rules_of("kube-system:host-checks", "default")
          assert rules == sorted([
              ([""], ["nodes"], [], ["list"]),
              ([""], ["persistentvolumeclaims"], [], ["list"]),
              (["postgresql.cnpg.io"], ["clusters"], [], ["list"]),
              (["barmancloud.cnpg.io"], ["objectstores"], [], ["list"]),
              (["volsync.backube"], ["replicationsources"], [], ["list"]),
              (["batch"], ["cronjobs"], ["offsite", "offsite-check-1", "offsite-check-2"], ["get"]),
              (["ceph.rook.io"], ["cephclusters"], ["rook-ceph"], ["get"]),
              (["kustomize.toolkit.fluxcd.io"], ["kustomizations"], [], ["list"]),
              (["helm.toolkit.fluxcd.io"], ["helmreleases"], [], ["list"]),
              (["source.toolkit.fluxcd.io"], ["gitrepositories", "helmcharts"], [], ["list"]),
              (["cert-manager.io"], ["certificates"], [], ["list"]),
              (["gateway.networking.k8s.io"], ["gateways"], [], ["list"]),
          ]), rules
          for denied in [
              "list secrets -A",
              "get secrets -n kube-system",
              "get pods --subresource=log -n default",
              "create pods --subresource=exec -n default",
              "get nodes --subresource=proxy",
              "list cronjobs -A",
              "get cronjobs/other -n default",
              "list configmaps -A",
              "list jobs -A",
              "get kustomizations.kustomize.toolkit.fluxcd.io/cluster -n flux-system",
              "watch helmreleases.helm.toolkit.fluxcd.io -A",
              "patch gitrepositories.source.toolkit.fluxcd.io/suveraen -n flux-system",
              "list buckets.source.toolkit.fluxcd.io -A",
              "list ocirepositories.source.toolkit.fluxcd.io -A",
              "list certificaterequests.cert-manager.io -A",
              "list issuers.cert-manager.io -A",
              "list orders.acme.cert-manager.io -A",
              "get gateways.gateway.networking.k8s.io/probe -n gateway",
              "list httproutes.gateway.networking.k8s.io -A",
          ]:
              server.fail(f"kubectl auth can-i {denied} {checker}")
          server.succeed(f"kubectl auth can-i get cronjobs/offsite -n default {checker}")

      # As if the checks had first found what each key names wrong as many seconds ago as given.
      def found_wrong(ago):
          server.succeed(
              f"cd /var/lib/private/host-checks && jq --argjson ago {shlex.quote(json.dumps(ago))}"
              " '. + ($ago | map_values(now - . | floor))' since.json > since.json.new && mv since.json.new since.json"
          )

      # As Flux's own CRDs have a condition, each field required.
      flux_ready = {
          "conditions": [
              {"type": "Ready", "status": "True", "reason": "Succeeded", "message": "", "lastTransitionTime": at("now")}
          ]
      }

      with subtest("An unready Flux source, and Flux on another release than the host's, reach the phone once, and so does their recovery"):
          # The test runs none of Flux's controllers, so its objects hold no status but what it gives them: none is
          # ready, and the root Kustomization applied nothing, while the server took its own release.
          found_wrong({"Flux GitRepository flux-system/suveraen": 2 * 3600, "Flux release": 2 * 86400})
          server.succeed("systemctl start host-checks")
          [late] = sent("Flux and the host on different releases; Flux not ready")
          assert keys(late["message"]) == pulls_late | {"New:", "Flux GitRepository flux-system/suveraen", "Flux release"}, late
          server.succeed("systemctl start host-checks")
          assert len([t for t in server.succeed("${ops} | jq -r .title").splitlines() if t.startswith("server: Flux")]) == 1
          release = server.succeed("cat ${nodes.server.suveraen.upgrade.revisionFile}").strip()
          set_status("gitrepository", "flux-system", "suveraen", flux_ready, "--subresource=status")
          set_status("kustomization", "flux-system", "cluster", flux_ready | {"lastAppliedRevision": f"main@sha1:{release}"},
                     "--subresource=status")
          server.succeed("systemctl start host-checks")
          [back] = sent("Flux and the host on one release again; Flux ready again")
          assert back.get("priority", 3) == 3, back

      with subtest("A suspended Kustomization reaches the phone once, and so does its resume"):
          create({
              "apiVersion": "kustomize.toolkit.fluxcd.io/v1",
              "kind": "Kustomization",
              "metadata": {"name": "probe", "namespace": "flux-system"},
              "spec": {"interval": "1h", "path": "./x", "prune": True, "sourceRef": {"kind": "GitRepository", "name": "suveraen"},
                       "suspend": True},
          })
          set_status("kustomization", "flux-system", "probe", flux_ready, "--subresource=status")
          found_wrong({"Flux Kustomization flux-system/probe suspended": 2 * 86400})
          server.succeed("systemctl start host-checks")
          [suspended] = sent("Flux suspended")
          assert keys(suspended["message"]) == pulls_late | {"New:", "Flux Kustomization flux-system/probe suspended"}, suspended
          assert suspended.get("priority", 3) == 3, suspended
          server.succeed("systemctl start host-checks")
          assert len(sent("Flux suspended")) == 1
          server.succeed("""kubectl -n flux-system patch kustomization probe --type merge -p '{"spec":{"suspend":false}}'""")
          server.succeed("systemctl start host-checks")
          [resumed] = sent("Flux resumed")
          assert resumed.get("priority", 3) == 3, resumed
          server.succeed("kubectl -n flux-system delete kustomization probe")

      with subtest("A certificate late to renew reaches the phone once, and so does its renewal"):
          # A private CA's, as the platform's own parts hold; the stand-in records no status of its own.
          create(certificate(None, "private", dnsNames=["barman-cloud"], issuerRef=own))

          def issued(before, after, renewal):
              set_status("certificates.cert-manager.io", "private", "probe",
                         {"notBefore": at(before), "notAfter": at(after), "renewalTime": at(renewal)})

          # Less than a tenth of its lifetime left.
          issued("-85 days", "+5 days", "-25 days")
          server.succeed("systemctl start host-checks")
          [late] = sent("certificate renewal late")
          assert keys(late["message"]) == pulls_late | {"New:", "certificate private/probe"}, late
          assert late["priority"] == 5, late
          server.succeed("systemctl start host-checks")
          assert len(sent("certificate renewal late")) == 1
          issued("now", "+90 days", "+60 days")
          server.succeed("systemctl start host-checks")
          [renewed] = sent("certificates renewed")
          assert renewed.get("priority", 3) == 3, renewed
          server.succeed("kubectl -n private delete certificates.cert-manager.io probe")

      with subtest("Late backups reach the phone once, and so does their recovery"):
          server.succeed("kubectl create namespace checks-db && kubectl create namespace checks-app")

          def meta(name, ns, max_age):
              return {"name": name, "namespace": ns, "annotations": {"suveraen/max-age": max_age}}

          def archiving(state, since="now"):
              return {"conditions": [{"type": "ContinuousArchiving", "status": state, "lastTransitionTime": at(since),
                                      "reason": "Probe", "message": "archive_command failed"}]}

          def backups(g1, g2):
              return {"serverRecoveryWindow": {f"postgres-{g}": {"lastSuccessfulBackupTime": at(t)}
                                               for g, t in [("g1", g1), ("g2", g2)]}}

          # A cluster on its second generation, whose first one's backups are recent and its own old.
          create({
              "apiVersion": "postgresql.cnpg.io/v1",
              "kind": "Cluster",
              "metadata": meta("postgres", "checks-db", "1h"),
              "spec": {"plugins": [{"name": "barman-cloud.cloudnative-pg.io", "isWALArchiver": True,
                                    "parameters": {"barmanObjectName": "postgres", "serverName": "postgres-g2"}}]},
              "status": archiving("True"),
          })
          create({"apiVersion": "barmancloud.cnpg.io/v1", "kind": "ObjectStore", "metadata": meta("postgres", "checks-db", "8d"),
                  "status": backups("now", "-9 days")})
          for ns, jobs in [("checks-db", ["offsite", "offsite-check-1", "offsite-check-2"]),
                           ("checks-app", ["offsite-check-1", "offsite-check-2"])]:
              for name in jobs:
                  job = {"spec": pod(ns)["spec"] | {"restartPolicy": "Never"}}
                  create({"apiVersion": "batch/v1", "kind": "CronJob", "metadata": meta(name, ns, "2h" if name == "offsite" else "3d"),
                          "spec": {"suspend": True, "schedule": "0 0 * * *", "jobTemplate": {"spec": {"template": job}}}})
                  set_status("cronjob", ns, name, {"lastSuccessfulTime": at("-3 hours" if name == "offsite" else "now")},
                             "--subresource=status")
          create({
              "apiVersion": "v1",
              "kind": "PersistentVolumeClaim",
              "metadata": {"name": "data", "namespace": "checks-app", "labels": {"suveraen/backup": "volsync"}},
              "spec": {"accessModes": ["ReadWriteOnce"], "resources": {"requests": {"storage": "1Gi"}}},
          })
          for n, synced in [(1, "now"), (2, "-48 hours")]:
              create({
                  "apiVersion": "volsync.backube/v1alpha1",
                  "kind": "ReplicationSource",
                  "metadata": meta(f"data-{n}", "checks-app", "3h"),
                  "spec": {"sourcePVC": "data", "trigger": {"schedule": "0 * * * *"}, "restic": {"repository": f"offsite-{n}"}},
                  "status": {"lastSyncTime": at(synced)},
              })

          # The probe file isn't there yet, but has been missed for less than its hour.
          server.succeed("systemctl start host-checks")
          [late] = sent("backups late: 3")
          assert keys(late["message"]) == pulls_late | {"New:", "checks-db/postgres base backup", "checks-db/offsite", "checks-app/data-2"}, late
          server.succeed("systemctl start host-checks")
          assert len([t for t in server.succeed("${ops} | jq -r .title").splitlines() if t.startswith("server: backups")]) == 1

          set_status("clusters.postgresql.cnpg.io", "checks-db", "postgres", archiving("False", "-2 hours"))
          server.succeed("touch -d '-2 hours' /var/lib/backup-probe")
          set_status("replicationsources.volsync.backube", "checks-app", "data-2", {"lastSyncTime": at("now")})
          server.succeed("systemctl start host-checks")
          [late] = sent("backups late: 2")
          before, new = late["message"].split("\nNew:\n")
          assert keys(new) == {"checks-db/postgres WAL archiving", "probe"}, late
          assert before.endswith("\nCleared: checks-app/data-2"), late

          set_status("clusters.postgresql.cnpg.io", "checks-db", "postgres", archiving("True"))
          set_status("objectstores.barmancloud.cnpg.io", "checks-db", "postgres", backups("-9 days", "now"))
          set_status("cronjob", "checks-db", "offsite", {"lastSuccessfulTime": at("now")}, "--subresource=status")
          server.succeed("touch /var/lib/backup-probe")
          server.succeed("systemctl start host-checks")
          [back] = sent("backups on time again")
          assert back.get("priority", 3) == 3, back
          server.succeed("kubectl delete namespace checks-db checks-app")

      with subtest("Ceph's health reaches the phone once per change"):
          muted = {"AUTH_INSECURE_CLIENT_KEY_TYPE": "HEALTH_WARN"}
          create({
              "apiVersion": "ceph.rook.io/v1",
              "kind": "CephCluster",
              "metadata": {"name": "rook-ceph", "namespace": "rook-ceph"},
              "spec": {"healthCheck": {"muteHealthWarning": {code: {"policy": "mute"} for code in muted}}},
          })

          # What the phone got from one check of Ceph reported so.
          def reported(health, details, checked="now"):
              said = "${ops} | jq -c 'select(.title | startswith(\"server: Ceph\"))'"
              before = len(server.succeed(said).splitlines())
              set_status("cephclusters.ceph.rook.io", "rook-ceph", "rook-ceph", {"ceph": {
                  "health": health,
                  "lastChecked": at(checked),
                  "details": {code: {"severity": severity, "message": f"{code} in a test"} for code, severity in details.items()},
              }})
              server.succeed("systemctl start host-checks")
              return [(m["title"], m.get("priority", 3)) for m in map(json.loads, server.succeed(said).splitlines()[before:])]

          assert reported("HEALTH_OK", muted) == []
          near = {"POOL_NEAR_FULL": "HEALTH_WARN"} | muted
          assert reported("HEALTH_WARN", near) == [("server: Ceph HEALTH_WARN: POOL_NEAR_FULL", 4)]
          assert reported("HEALTH_WARN", near) == []
          assert reported("HEALTH_ERR", near | {"PG_DAMAGED": "HEALTH_ERR"}) == [("server: Ceph HEALTH_ERR: PG_DAMAGED", 5)]
          assert reported("HEALTH_OK", muted) == [("server: Ceph healthy again", 3)]
          assert reported("HEALTH_OK", muted, "-2 hours") == [("server: Ceph status not updated", 4)]
          server.succeed("kubectl -n rook-ceph delete cephclusters.ceph.rook.io rook-ceph")

      with subtest("A node address that leaves STUN unanswered reaches the phone once, and so does its answer"):
          server.succeed("systemctl stop coturn")
          server.succeed("systemctl start host-checks")
          # The title counts its findings, one for each of the node's addresses.
          [unanswered] = sent(f"STUN unanswered: {len(node_addresses)}")
          assert keys(unanswered["message"]) == pulls_late | {"New:"} | {f"STUN {a}" for a in node_addresses}, unanswered
          server.succeed("systemctl start host-checks")
          assert len(sent(f"STUN unanswered: {len(node_addresses)}")) == 1
          server.succeed("systemctl start coturn")
          for address in node_addresses:
              server.wait_until_succeeds(f"{stunclient} -t 1000 -p {stun_port} {address}", timeout=90)
          server.succeed("systemctl start host-checks")
          [answered] = sent("STUN answered again")
          assert answered.get("priority", 3) == 3, answered

      with subtest("With the cluster down, the server says so"):
          server.succeed("systemctl stop k3s")
          # What k3s serves the metrics goes with it, which stands while the cluster can't be read.
          retry(lambda _: {"state": "firing", "key": "kubelet"} in found_by("target down"), timeout_seconds=300)
          # As if the last good read were an hour ago.
          server.succeed("echo $(( $(date +%s) - 3600 )) > /var/lib/private/host-checks/last-read")
          server.succeed("systemctl start host-checks")
          assert len(sent("cluster status unreadable")) == 1
          server.succeed(
              "journalctl -u host-checks -o cat"
              " | grep -qF \"unknown metric target down kubelet: held, as the cluster can't be read\""
          )
          server.succeed("systemctl start k3s")
          # Ready doesn't mean the custom resources are served yet: until their caches fill they answer 429.
          for path in [
              "/api/v1/nodes", "/api/v1/persistentvolumeclaims", "/apis/postgresql.cnpg.io/v1/clusters",
              "/apis/barmancloud.cnpg.io/v1/objectstores", "/apis/volsync.backube/v1alpha1/replicationsources",
              "/apis/ceph.rook.io/v1/cephclusters", "/apis/kustomize.toolkit.fluxcd.io/v1/kustomizations",
              "/apis/helm.toolkit.fluxcd.io/v2/helmreleases", "/apis/source.toolkit.fluxcd.io/v1/gitrepositories",
              "/apis/source.toolkit.fluxcd.io/v1/helmcharts", "/apis/cert-manager.io/v1/certificates",
              "/apis/gateway.networking.k8s.io/v1/namespaces/gateway/gateways",
          ]:
              server.wait_until_succeeds(f"kubectl get --raw {path}", timeout=300)
          # Read again, and what k3s serves the metrics, which may not answer yet, stands.
          server.succeed("systemctl start host-checks")
          assert len(sent("cluster status readable again")) == 1
          # And answers before the later subtests' checks, by when the cluster has been read again for longer than a rule
          # holds.
          server.wait_until_succeeds(
              "suveraen-metrics check | jq -e '[.rules[] | select(.name == \"target down\") | .alerts[]"
              " | select(.state == \"firing\" and (.stabilizing | not))] == []'",
              timeout=300,
          )

      with subtest("With the rule evaluator stopped, the server says so, and so does its return"):
          server.succeed("systemctl stop vmalert")
          # As if the rules had last been checked an hour ago.
          found_wrong({"metric rules": 3600})
          server.succeed("systemctl start host-checks")
          [unchecked] = sent("metric rules unchecked")
          assert keys(unchecked["message"]) == pulls_late | {"New:", "metric rules"}, unchecked
          server.succeed("systemctl start host-checks")
          assert len(sent("metric rules unchecked")) == 1
          server.succeed("systemctl start vmalert")
          server.wait_until_succeeds(
              "suveraen-metrics check | jq -e 'any(.rules[]; .name == \"Watchdog\" and any(.alerts[]; .state == \"firing\"))'",
              timeout=180,
          )
          server.succeed("systemctl start host-checks")
          [back] = sent("metric rules checked again")
          assert back.get("priority", 3) == 3, back

      with subtest("A failed unit reaches the phone once, and so does its reset"):
          server.succeed("systemd-run --unit=probe false")
          retry(lambda _: {"state": "firing", "key": "probe.service"} in found_by("units failed"), timeout_seconds=300)
          server.succeed("systemctl start host-checks")
          [failed] = sent("units failed")
          assert keys(failed["message"]) == pulls_late | {"New:", "metric units failed probe.service"}, failed
          server.succeed("systemctl start host-checks")
          assert len(sent("units failed")) == 1
          server.succeed("systemctl reset-failed probe")
          retry(lambda _: found_by("units failed") == [], timeout_seconds=300)
          server.succeed("systemctl start host-checks")
          [back] = sent("units no longer failed")
          assert back.get("priority", 3) == 3, back

      with subtest("A dataset past its line reaches the phone once, and so does its recovery"):
          dataset = "${nodes.server.suveraen.storage.unsnapshotted.probe.path}"
          server.succeed(f"mkdir -p {dataset} && mount -t tmpfs -o size=16m dataset-probe {dataset}")
          server.succeed(f"head -c 15M /dev/zero > {dataset}/fill && systemctl start suveraen-metrics-textfile-datasets")
          retry(lambda _: {"state": "firing", "key": dataset} in found_by("datasets nearly full"), timeout_seconds=300)
          server.succeed("systemctl start host-checks")
          [full] = sent("datasets nearly full")
          assert keys(full["message"]) == pulls_late | {"New:", f"metric datasets nearly full {dataset}"}, full
          server.succeed("systemctl start host-checks")
          assert len(sent("datasets nearly full")) == 1
          server.succeed(f"rm {dataset}/fill && systemctl start suveraen-metrics-textfile-datasets")
          retry(lambda _: found_by("datasets nearly full") == [], timeout_seconds=300)
          server.succeed("systemctl start host-checks")
          [back] = sent("datasets have room again")
          assert back.get("priority", 3) == 3, back
          server.succeed(f"umount {dataset}")

      # A pod of a tenant's, as the restricted standard has it, that runs busybox's command.
      def tenant_pod(name, command, restart="Always", memory=None):
          obj = pod("alpha-hello")
          obj["metadata"]["name"] = name
          obj["spec"]["restartPolicy"] = restart
          [container] = obj["spec"]["containers"]
          container |= {"name": name, "command": command}
          if memory:
              container["resources"] = {"limits": {"memory": memory}}
          return obj

      # Whether a rule finds a key firing, once the metrics' writer has read the containers again.
      def fires(rule, key):
          server.succeed("systemctl start suveraen-metrics-textfile-containers")
          return {"state": "firing", "key": key} in found_by(rule)

      def gone(rule):
          server.succeed("systemctl start suveraen-metrics-textfile-containers")
          return found_by(rule) == []

      with subtest("A container that keeps restarting reaches the phone once, and so does its end"):
          create(tenant_pod("crashing", ["sh", "-c", "exit 1"]))
          # Started again three times within a couple of minutes, as the kubelet backs off.
          retry(lambda _: fires("containers restarting", "alpha-hello/crashing/crashing"), timeout_seconds=600)
          server.succeed("systemctl start host-checks")
          [crashing] = sent("containers restarting")
          assert keys(crashing["message"]) == pulls_late | {"New:", "metric containers restarting alpha-hello/crashing/crashing"}, crashing
          server.succeed("systemctl start host-checks")
          assert len(sent("containers restarting")) == 1
          server.succeed("kubectl -n alpha-hello delete pod crashing")
          retry(lambda _: gone("containers restarting"), timeout_seconds=300)
          server.succeed("systemctl start host-checks")
          [back] = sent("containers no longer restarting")
          assert back.get("priority", 3) == 3, back

      with subtest("A container the kernel kills for memory reaches the phone once, and so does its end"):
          create(tenant_pod("oom", ["dd", "if=/dev/zero", "of=/dev/null", "bs=64M", "count=1"], "Never", "32Mi"))
          # Killed, whatever the runtime records: it may find the cgroup gone that would tell it why.
          server.wait_until_succeeds(
              "kubectl -n alpha-hello get pod oom -o jsonpath='{.status.containerStatuses[0].state.terminated.exitCode}'"
              " | grep -x 137",
              timeout=120,
          )
          # What the runtime gave as its reason, for a run that fails below.
          print(server.succeed(
              "kubectl -n alpha-hello get pod oom -o jsonpath='{.status.containerStatuses[0].state.terminated}'"
          ))
          retry(lambda _: fires("OOM kills", "alpha-hello/oom/oom"), timeout_seconds=300)
          server.succeed("systemctl start host-checks")
          [killed] = sent("OOM kills")
          assert keys(killed["message"]) == pulls_late | {"New:", "metric OOM kills alpha-hello/oom/oom"}, killed
          server.succeed("systemctl start host-checks")
          assert len(sent("OOM kills")) == 1
          # With its pod gone, the kill is the host's no more, though it lies within the hour.
          server.succeed("kubectl -n alpha-hello delete pod oom")
          retry(lambda _: gone("OOM kills"), timeout_seconds=300)
          server.succeed("systemctl start host-checks")
          [back] = sent("no more OOM kills")
          assert back.get("priority", 3) == 3, back

      snapshots = "/var/lib/rancher/k3s/server/db/snapshots"
      platform = "${platformBucket}"
      providers = ${
        builtins.toJSON (pkgs.lib.genAttrs [ "1" "2" ] (n: "${s3Address n}:${toString s3Port}"))
      }

      # A new etcd snapshot, as if k3s had made it a while ago: the copy leaves out one younger than a minute, which
      # may still be being written.
      def snapshot(name):
          server.succeed(f"k3s etcd-snapshot save --name {name}")
          [path] = server.succeed(f"ls {snapshots}/{name}-*.zip").split()
          server.succeed(f"touch -d '-2 minutes' {path}")
          return path.removeprefix(f"{snapshots}/")

      def copies(n):
          return f"/var/lib/s3-{n}/data/{platform}/hosts/server/etcd"

      # What provider n holds of the platform's bucket, old versions included.
      def held(n):
          return watcher.succeed(f"find /var/lib/s3-{n}/data/{platform} /var/lib/s3-{n}/versions -type f -printf '%p %s %T@\\n'")

      def stamp(n):
          return server.succeed(f"stat -c %Y /var/lib/offsite/state/etcd.{n}").strip()

      def mtime(name):
          return server.succeed(f"stat -c %Y {snapshots}/{name}").strip()

      def refused_at(n, key, args):
          status, out = watcher.execute(
              f"AWS_ACCESS_KEY_ID={key} AWS_SECRET_ACCESS_KEY={key}-test-secret AWS_DEFAULT_REGION=us-east-1"
              f" AWS_ENDPOINT_URL=http://{providers[str(n)]} HOME=/tmp aws {args} 2>&1"
          )
          assert status != 0 and "AccessDenied" in out, (n, args, out)

      with subtest("The server's etcd snapshots reach both providers encrypted to the recovery keys, under a prefix its key can neither leave nor empty"):
          marker = f"plain-marker-{secrets.token_hex(8)}"
          server.succeed(
              f"kubectl create configmap marker --from-literal=value={marker}"
              " && kubectl create secret generic drill --from-literal=value=kept"
          )
          drill = snapshot("drill")
          server.succeed("systemctl start offsite")
          for n in [1, 2]:
              watcher.succeed(f"test -s {copies(n)}/{drill}.age")
              watcher.succeed(
                  f"find /var/lib/s3-{n}/data/{platform}/hosts -type f"
                  " | while read -r f; do test \"$(head -c 21 \"$f\")\" = age-encryption.org/v1 || exit 1; done"
              )
              watcher.fail(f"grep -rqF {marker} /var/lib/s3-{n}")
              watcher.succeed(
                  f"age -d -i ${keys.snakeOilEd25519PrivateKey} -o /tmp/drill.zip {copies(n)}/{drill}.age"
                  f" && unzip -p /tmp/drill.zip | grep -aqF {marker}"
              )
              key = f"server-{n}"
              refused_at(n, key, f"s3api delete-object --bucket {platform} --key hosts/server/etcd/{drill}.age")
              refused_at(n, key, f"s3api list-objects-v2 --bucket {platform} --prefix hosts/other/")
              refused_at(n, key, f"s3api put-object --bucket {platform} --key kit/x --body /etc/hostname")
              refused_at(n, key, f"s3api get-object --bucket {platform} --key kit/marker /tmp/marker")
              assert stamp(n) == mtime(drill), (n, stamp(n), mtime(drill))
          uploaded = {n: held(n) for n in [1, 2]}
          server.succeed("systemctl start offsite")
          assert {n: held(n) for n in [1, 2]} == uploaded, uploaded
          # Nor is a snapshot encrypted again once its copy has left the spool, as when a rollback brings an older one
          # back among the newest: the providers would take the new ciphertext for a changed copy.
          server.succeed(f"rm /var/lib/offsite/spool/etcd/{drill}.age && systemctl start offsite")
          server.fail(f"test -e /var/lib/offsite/spool/etcd/{drill}.age")
          assert {n: held(n) for n in [1, 2]} == uploaded, uploaded

      with subtest("A provider that is down holds up neither the other's copy nor the alert"):
          watcher.succeed("systemctl stop s3-1")
          first = stamp(1)
          drill2 = snapshot("drill2")
          server.fail("systemctl start offsite")
          # The alert carries the unit's journal, which names the provider.
          server.wait_until_succeeds(
              "${ops} | jq -r 'select(.title == \"server: offsite.service failed\") | .message'"
              " | grep -Fx 'The copy to 1 failed.'"
          )
          watcher.succeed(f"test -s {copies(2)}/{drill2}.age")
          watcher.fail(f"test -e {copies(1)}/{drill2}.age")
          assert stamp(2) == mtime(drill2) and stamp(1) == first, (stamp(1), stamp(2), first)
          watcher.succeed("systemctl start s3-1")
          watcher.wait_until_succeeds(f"curl -s -o /dev/null http://{providers['1']}")
          server.succeed("systemctl start offsite")
          watcher.succeed(f"test -s {copies(1)}/{drill2}.age")
          assert stamp(1) == mtime(drill2), stamp(1)

      with subtest("The watcher keeps no record of who reads alerts"):
          # The phone account has read alerts through nginx above.
          watcher.fail("test -s /var/log/nginx/access.log")

      with subtest("The watcher raises an alert when the server goes quiet"):
          watcher.wait_until_succeeds(
              "curl -fsS http://127.0.0.1:8080/api/v1/endpoints/statuses"
              " | jq -e '.[] | select(.key == \"servers_server\") | .results | any(.success)'",
              timeout=120,
          )
          # Gatus may have alerted before the first heartbeat; only a new alert counts.
          count = "${ops} | grep -c '{}.*No heartbeat from server' || true"
          before = int(server.succeed(count.format("triggered")).strip())
          server.succeed("systemctl stop heartbeat.timer")
          server.wait_until_succeeds(f"test $({count.format('triggered')}) -gt {before}", timeout=300)

      with subtest("The watcher says so when the server reports in again"):
          resolved = int(server.succeed(count.format("resolved")).strip())
          server.succeed("systemctl start heartbeat.timer")
          server.wait_until_succeeds(f"test $({count.format('resolved')}) -gt {resolved}", timeout=300)

      with subtest("The watcher raises an alert when the server's checks stop, and says so when they run again"):
          stopped = int(server.succeed(count.format("triggered")).strip())
          # As if the checks had last run a day ago, and the server had booted before that.
          server.succeed(
              "touch -d '-1 day' /var/lib/private/host-checks/checked"
              " && echo $(( $(date +%s) - 2 * 86400 )) > /run/heartbeat/booted"
          )
          server.wait_until_succeeds(f"test $({count.format('triggered')}) -gt {stopped}", timeout=300)
          # Why, the server's journal tells alone: Gatus, whose page is public, holds a failure that names nothing. It
          # answers from a cache of its own for a few seconds.
          server.succeed("journalctl -u heartbeat -o cat | grep -q 'Reported unhealthy: .*checks stale'")
          watcher.wait_until_succeeds(
              "curl -fsS http://127.0.0.1:8080/api/v1/endpoints/statuses"
              " | jq -e '.[] | select(.key == \"servers_server\") | any(.results[]; (.success | not) and (.errors // []) == [])'",
              timeout=60,
          )
          again = int(server.succeed(count.format("resolved")).strip())
          server.succeed("systemctl start host-checks")
          server.wait_until_succeeds(f"test $({count.format('resolved')}) -gt {again}", timeout=300)

      # Gatus's own words, with the alert's description.
      unlock_said = (
          "${ops} | jq -r 'select(.title == \"Gatus: unlock/${unlock.name}\") | .message'"
          " | grep -xF 'An alert has been {}: ${unlock.name} is waiting for its disk passphrase'"
      )

      with subtest("The watcher raises an alert while the server waits for its disk passphrase"):
          # The running server's firewall keeps the boot-time port closed, which Gatus reads as not waiting.
          watcher.succeed(
              "curl -fsS http://127.0.0.1:8080/api/v1/endpoints/statuses"
              " | jq -e '.[] | select(.key == \"unlock_${unlock.name}\") | .results | length > 0 and all(.success)'"
          )
          triggered = "triggered due to having failed 1 time(s) in a row with the following description"
          server.fail(unlock_said.format(triggered))
          # Stands in for the boot-time SSH server, which runs before any firewall.
          server.succeed("nixos-firewall-tool open tcp ${toString unlock.port}")
          server.succeed("systemd-run --unit=unlock-port nc -lk ${unlock.address} ${toString unlock.port}")
          server.wait_until_succeeds(unlock_said.format(triggered), timeout=180)

      with subtest("The watcher says so when the server no longer waits"):
          server.succeed("systemctl stop unlock-port && nixos-firewall-tool reset")
          server.wait_until_succeeds(
              unlock_said.format("resolved after passing successfully 1 time(s) in a row with the following description"),
              timeout=180,
          )

      # What reached the second channel with this title, as the phone reads it there.
      def fell_back(title):
          out = server.succeed(
              "curl -fsS 'http://127.0.0.1:2587/fallback/json?poll=1'"
              f" | jq -c --arg t {shlex.quote(f'server: {title}')} 'select(.title == $t)'"
          )
          return [json.loads(line) for line in out.splitlines()]

      with subtest("The server tells through its second channel when the watcher's ntfy stops answering"):
          unanswered = "watcher's ntfy not answering"
          told = len(fell_back(unanswered))
          watcher.succeed("systemctl stop ntfy-sh")
          retry(lambda _: len(fell_back(unanswered)) > told, timeout_seconds=300)
          assert fell_back(unanswered)[-1].get("priority") == 5, fell_back(unanswered)

      with subtest("The server's daily publish goes the way alerts do, and when it gets nowhere, the heartbeat says so"):
          undelivered = "/var/lib/suveraen-alert/undelivered"
          # The watcher's ntfy is still down, and the alert about it has gone out.
          server.succeed("systemctl start alert-probe")
          server.succeed(f"test -e {undelivered}")
          server.wait_until_succeeds(
              "journalctl -u heartbeat -o cat | grep -q 'Reported unhealthy: alerts not delivered'", timeout=120
          )
          watcher.succeed("systemctl start ntfy-sh")
          watcher.wait_until_succeeds("curl -fsS http://127.0.0.1:2586/v1/health")
          # The server says so through it, now that it answers again.
          retry(lambda _: len(sent("watcher's ntfy answering again")) == 1, timeout_seconds=120)
          assert sent("watcher's ntfy answering again")[0].get("priority", 3) == 3
          server.succeed("systemctl start alert-probe")
          server.succeed(f"test ! -e {undelivered}")
          # At the lowest priority, on a topic of its own.
          probes = server.succeed("curl -fsS ${phone} 'http://alerts.test/probe/json?poll=1'").splitlines()
          priorities = [m.get("priority") for m in map(json.loads, probes) if m.get("title") == "server: alerts get through"]
          assert priorities and set(priorities) == {1}, probes

      with subtest("The server falls back to its second channel when the watcher is gone"):
          watcher.succeed("systemctl stop nginx")
          server.wait_until_succeeds(
              "curl -fsS 'http://127.0.0.1:2587/fallback/json?poll=1' | grep 'server: heartbeat.service failed'",
              timeout=300,
          )

      with subtest("A wiped server comes back from a provider's copy, decrypted with a recovery key, with its token file and not another, which leaves a running one as it was"):
          server.succeed("sha256sum /var/lib/rancher/k3s/server/token > /root/token.sum")
          # As the operator does: the newest copy at a provider, read with the kit's key and decrypted off the server.
          kit = (
              "RCLONE_CONFIG_KIT_TYPE=s3 RCLONE_CONFIG_KIT_PROVIDER=Other RCLONE_CONFIG_KIT_REGION=us-east-1"
              f" RCLONE_CONFIG_KIT_ENDPOINT=http://{providers['2']} RCLONE_CONFIG_KIT_ACCESS_KEY_ID=kit-2"
              " RCLONE_CONFIG_KIT_SECRET_ACCESS_KEY=kit-2-test-secret HOME=/tmp"
          )
          etcd = f"kit:{platform}/hosts/server/etcd/"
          newest = watcher.succeed(
              f"{kit} rclone lsf --files-only --format tp {etcd} | sort | tail -n 1 | cut -d ';' -f 2"
          ).strip()
          assert newest == f"{drill2}.age", newest
          watcher.succeed(
              f"{kit} rclone cat {etcd}{newest} | age -d -i ${keys.snakeOilEd25519PrivateKey} > /tmp/shared/restore.zip"
          )

          # It prints k3s's whole log, which is long.
          def restored(args="", timeout=600):
              status = server.execute(
                  f"timeout {timeout} suveraen-etcd-restore {args} < /tmp/shared/restore.zip"
                  " > /tmp/shared/restore.log 2>&1"
              )[0]
              return status, (server.shared_dir / "restore.log").read_text(errors="replace")

          other_token = "--token-file ${pkgs.writeText "other-token" "not-the-cluster-token"}"
          # In place, a token the snapshot wasn't made with fails and leaves the server as it was, with its own database
          # and credentials, so it starts again.
          server.succeed("kubectl create configmap since --from-literal=value=kept")
          status, out = restored(other_token, timeout=300)
          assert status != 0 and "the server is as it was" in out, (status, out[-2000:])
          server.fail("systemctl is-active k3s")
          server.succeed("systemctl start k3s")
          server.wait_until_succeeds("kubectl get configmap since", timeout=300)
          # What a new machine has: no CA, keys, encryption config or token of its own.
          wipe = (
              "systemctl stop k3s && rm -rf /var/lib/rancher/k3s/server"
              " && systemd-tmpfiles --create --prefix=/var/lib/rancher/k3s/server"
          )
          server.succeed(wipe)
          status, out = restored(other_token, timeout=300)
          assert status != 0 and "encrypted with different token" in out, (status, out[-2000:])
          server.fail("systemctl is-active k3s")
          server.succeed(wipe)
          status, out = restored()
          assert status == 0 and "membership has been reset" in out, (status, out[-2000:])
          server.succeed("test ! -e /var/lib/rancher/k3s/server/db/restore")
          server.wait_until_succeeds(
              "kubectl get secret drill -o jsonpath='{.data.value}' | base64 -d | grep -x kept", timeout=300
          )
          server.succeed(f"kubectl get configmap marker -o jsonpath='{{.data.value}}' | grep -x {marker}")
          server.succeed("sha256sum -c /root/token.sum")
          stored_with_secretbox()
    '';
}
