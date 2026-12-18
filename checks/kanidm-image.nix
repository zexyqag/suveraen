# Pins Kanidm's image, in a copy of its app's HelmRelease and a pin of its own, from a registry on loopback. Where no
# registry answers, there is nothing to ask at the client's own version, and a newer client's tag can't be told missing.
# From the registry, while it holds no tag of the client's version, a prerelease's and a longer version's alone, the
# tool exits 3 and changes nothing; then it pins the digest the tag names, keeps it once the tag moves, refuses a client
# older than the pin and orders 1.2.10 after 1.2.4.
{
  pkgs,
  kanidm-image,
  helmRelease,
}:
let
  at = version: pkgs.lib.getExe (kanidm-image version);
in
pkgs.runCommand "kanidm-image-test"
  {
    nativeBuildInputs = [
      pkgs.git
      pkgs.distribution
      pkgs.regclient
      pkgs.yq-go
    ];
  }
  ''
    export HOME=$PWD
    cat > registry.yml << EOF
    version: 0.1
    storage:
      filesystem:
        rootdirectory: $PWD/registry
    http:
      addr: 127.0.0.1:5000
    EOF
    git init -q repo
    cd repo
    app=kubernetes/apps/kanidm/app
    mkdir -p $app
    cp ${helmRelease} $app/helmrelease.yaml
    chmod u+w $app/helmrelease.yaml
    repository=.spec.values.controllers.kanidm.containers.app.image.repository
    zero=sha256:$(printf %064d 0)
    echo "tag=1.2.3@$zero" > $app/image.env

    # The app's own HelmRelease names the image where the tool reads it.
    yq -e "$repository" $app/helmrelease.yaml > /dev/null
    yq -i "$repository = \"localhost:5001/kanidm/server\"" $app/helmrelease.yaml
    # Its output through an assignment, which fails when the tool does: inside [ ], its status would go unread.
    move=$(${at "1.2.3"})
    [ -z "$move" ]
    if ${at "1.2.4"} 2> ../err; then exit 1; else [ $? = 1 ]; fi
    [ "$(cat $app/image.env)" = "tag=1.2.3@$zero" ]

    registry serve ../registry.yml > ../registry.log 2>&1 &
    for _ in $(seq 100); do regctl registry set localhost:5000 --tls disabled 2> /dev/null && break; sleep 0.1; done
    image=localhost:5000/kanidm/server
    yq -i "$repository = \"$image\"" $app/helmrelease.yaml
    put() { echo "$2" | regctl artifact put --artifact-type application/vnd.test $image:$1; }
    put 1.2.3 three
    put 1.2.4-dev dev
    put 1.2.40 forty
    if ${at "1.2.4"} 2> ../err; then exit 1; else [ $? = 3 ]; fi
    grep -qF "$image has no image of 1.2.4" ../err
    [ "$(cat $app/image.env)" = "tag=1.2.3@$zero" ]
    put 1.2.4 four
    four=$(regctl image digest $image:1.2.4)
    move=$(${at "1.2.4"})
    [ "$move" = "kanidm: 1.2.3 to 1.2.4" ]
    [ "$(cat $app/image.env)" = "tag=1.2.4@$four" ]
    put 1.2.4 moved
    move=$(${at "1.2.4"})
    [ -z "$move" ]
    [ "$(cat $app/image.env)" = "tag=1.2.4@$four" ]
    if ${at "1.2.3"} 2> ../err; then exit 1; fi
    grep -qF "The servers' Kanidm client, 1.2.3, is older than the image pinned, 1.2.4" ../err
    put 1.2.10 ten
    move=$(${at "1.2.10"})
    [ "$move" = "kanidm: 1.2.4 to 1.2.10" ]
    [ "$(cat $app/image.env)" = "tag=1.2.10@$(regctl image digest $image:1.2.10)" ]
    touch $out
  ''
