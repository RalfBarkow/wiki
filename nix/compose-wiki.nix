# composeWiki { base; plugins; }: a Wiki package from BASE and a list of plugin packages (RalfBarkow/hyperdoc,
# dreyeck/work/wiki-plugin-aspects.lisp, slice s1). It generalizes mech-composition's nix/wiki-profile.nix, which puts
# one Mech into one base: each plugin goes to node_modules and into the dependencies of package.json, because the Wiki
# server reads its plugins there and nowhere else (wiki-server lib/plugins.js).
#
# A plugin is { name; package; server ? null; source ? null; }. PACKAGE is a built plugin directory (package.json,
# client/). A package with server/server.js runs inside the Wiki server's process, so SERVER must then say what becomes
# of it: "omit" leaves the directory server/ out, "run" keeps it. Unsaid, the build fails.
# wiki-composition.json in the package records what was composed.
{ base, plugins }:
let
  record = builtins.toJSON (map (p: {
    inherit (p) name;
    package = "${p.package}";
    server = p.server or null;
    source = p.source or null;
  }) plugins);
in
if plugins == [ ] then base else
base.overrideAttrs (old: {
  pname = "${old.pname}-with-plugins";
  postInstall = (old.postInstall or "") + ''
    node - "$out/lib/node_modules/wiki" <<'COMPOSE'
    const fs = require('node:fs')
    const path = require('node:path')
    const assert = require('node:assert/strict')
    const { createHash } = require('node:crypto')
    const root = process.argv[2]
    const pkgFile = path.join(root, 'package.json')
    const pkg = JSON.parse(fs.readFileSync(pkgFile, 'utf8'))
    const composed = ${record}.map(({ name, package: from, server, source }) => {
      assert.match(name, /^wiki-plugin-[a-z0-9-]+$/)
      const target = path.join(root, 'node_modules', name)
      assert(!(name in pkg.dependencies) && !fs.existsSync(target), name + ' is already in the base')
      const { name: declared, version } = JSON.parse(fs.readFileSync(path.join(from, 'package.json'), 'utf8'))
      assert.equal(declared, name)
      const type = name.slice('wiki-plugin-'.length)
      const client = createHash('sha256').update(fs.readFileSync(path.join(from, 'client', type + '.js'))).digest('hex')
      const hasServer = fs.existsSync(path.join(from, 'server', 'server.js'))
      assert(hasServer ? ['omit', 'run'].includes(server) : server === null,
        name + (hasServer ? ' has server code: say server = "omit" or "run"' : ' has no server code: leave server out'))
      const omitted = path.join(from, 'server')
      fs.cpSync(from, target, { recursive: true, filter: file => !(server === 'omit' && file === omitted) })
      pkg.dependencies[name] = version
      return { name, version, clientSha256: client, server, source }
    })
    fs.writeFileSync(pkgFile, JSON.stringify(pkg, null, 2) + '\n')
    fs.writeFileSync(path.join(root, 'wiki-composition.json'),
      JSON.stringify({ base: pkg.version, plugins: composed }, null, 2) + '\n')
    COMPOSE
  '';
  passthru = (old.passthru or { }) // { inherit plugins; wikiBase = base; };
})
