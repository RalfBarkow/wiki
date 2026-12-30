{
  description = "Shared FedWiki 0.41.2 and NGINX security packages";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/5e2305d577ca00acbba631b05cb1094d172b29f3";

  outputs = { self, nixpkgs }:
    let
      inherit (nixpkgs) lib;
      forSystems = lib.genAttrs [
        "x86_64-linux"
        "aarch64-linux"
        "x86_64-darwin"
        "aarch64-darwin"
      ];
      nginxModule = output: { config, lib, pkgs, ... }:
        let nginx = self.packages.${pkgs.stdenv.hostPlatform.system}.${output};
        in {
          services.nginx.package = lib.mkDefault nginx;
          assertions = [{
            assertion = config.services.nginx.enable && config.services.nginx.package == nginx;
            message = "Enable NGINX and select the pinned NGINX ${nginx.version} package for this server.";
          }];
        };
    in
    {
      # A Wiki package from a base and a list of plugins; selects nothing by itself.
      lib.composeWiki = import ./nix/compose-wiki.nix;

      packages = forSystems (system:
        let
          pkgs = import nixpkgs { inherit system; };
          wiki = import ./nix/wiki.nix { inherit pkgs; };
          nginx = import ./nix/nginx.nix { inherit pkgs; };
        in
        {
          inherit wiki;
          default = wiki;
        }
        // lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
          nginx = nginx.stable;
          nginx-mainline = nginx.mainline;
          nginx-stable = nginx.stable;
        });

      nixosModules = {
        nginx-security = nginxModule "nginx-stable";
        nginx-mainline = nginxModule "nginx-mainline";
        nginx-stable = nginxModule "nginx-stable";
      };

      checks = lib.genAttrs [ "x86_64-linux" "aarch64-linux" ] (system:
        let
          pkgs = import nixpkgs { inherit system; };
          inherit (self.packages.${system}) wiki nginx-mainline nginx-stable;
          checkNginx = variant: version:
            pkgs.runCommand "check-nginx-${version}" { } ''
              ${variant}/bin/nginx -v > "$out" 2>&1
              grep -Fx 'nginx version: nginx/${version}' "$out"
            '';
          # A plugin of two files, and the Wiki composed with it and without its server code.
          probe = pkgs.runCommand "wiki-plugin-probe" { } ''
            mkdir -p $out/client $out/server
            echo '{"name":"wiki-plugin-probe","version":"1.0.0","type":"module"}' > $out/package.json
            echo 'window.plugins.probe = { emit() {}, bind() {} }' > $out/client/probe.js
            echo 'export function startServer({ app }) { app.get("/plugin/probe", (_, res) => res.send("server code")) }' > $out/server/server.js
          '';
          withProbe = server: self.lib.composeWiki {
            base = wiki;
            plugins = [{ name = "wiki-plugin-probe"; package = probe; inherit server; }];
          };
        in {
          # The composed Wiki lists and serves the plugin; its server code runs only when kept. Unsaid is refused.
          compose-wiki = pkgs.runCommand "check-compose-wiki" {
            nativeBuildInputs = [ pkgs.curl pkgs.jq ];
            unsaid = pkgs.testers.testBuildFailure (withProbe null);
          } ''
            grep -F 'say server = "omit" or "run"' "$unsaid/testBuildFailure.log"
            serve() {
              mkdir -p "$3"
              "$1/bin/wiki" --data "$3" --host 127.0.0.1 --port "$2" > "$3.log" 2>&1 &
              curl -sf --retry 30 --retry-delay 1 --retry-connrefused "http://127.0.0.1:$2/system/plugins.json" |
                jq -e 'index("probe") and length == 41'
              curl -sfI "http://127.0.0.1:$2/plugins/probe/probe.js" | grep -i '^content-type: text/javascript'
            }
            serve ${withProbe "omit"} 3001 "$PWD/omit"
            serve ${withProbe "run"} 3002 "$PWD/run"
            sleep 1
            test "$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:3001/plugin/probe)" = 404
            test "$(curl -s http://127.0.0.1:3002/plugin/probe)" = 'server code'
            jq . ${withProbe "omit"}/lib/node_modules/wiki/wiki-composition.json > "$out"
          '';
          wiki = pkgs.runCommand "check-fedwiki-0.41.2" { } ''
            ${wiki}/bin/wiki --version > "$out"
            grep -F '0.41.2' "$out"
          '';
          nginx-mainline = checkNginx nginx-mainline "1.31.10";
          nginx-stable = checkNginx nginx-stable "1.30.8";
        });
    };
}
