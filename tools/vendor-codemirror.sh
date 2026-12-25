#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Rebuilds vendor/codemirror.js from npm. Versions are pinned so the result is repeatable.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd); dir=$(mktemp -d); trap 'rm -rf "$dir"' EXIT
cp "$here/tools/codemirror-entry.js" "$dir/entry.js"; cd "$dir"
npm init -y >/dev/null
npm install --silent --save-exact @codemirror/state@6.7.6 @codemirror/view@6.44.5 @codemirror/commands@6.11.2 @codemirror/autocomplete@6.20.4 \
  @codemirror/search@6.7.3 @codemirror/lint@6.9.8 @codemirror/language@6.13.1 @lezer/highlight@1.2.5 esbuild@0.28.2
npx esbuild entry.js --bundle --minify --format=esm --legal-comments=none --metafile=meta.json --outfile="$here/vendor/codemirror.js" \
  --banner:js="/* CodeMirror 6 (https://codemirror.net), MIT, notices in LICENSE-codemirror.txt: bundled by tools/vendor-codemirror.sh */"
# The MIT licence asks for its notice in every copy: collect it from each package that is in the bundle.
node -e '
  const fs = require("fs"), dirs = new Set(Object.keys(require("./meta.json").inputs).map(f => /^(.*node_modules\/(?:@[^/]+\/)?[^/]+)\//.exec(f)?.[1]).filter(Boolean))
  console.log([...dirs].sort().map(d => { const p = JSON.parse(fs.readFileSync(d + "/package.json")); if (p.license !== "MIT") throw new Error(p.name + " is " + p.license)
    return `${p.name} ${p.version}\n\n${fs.readFileSync(d + "/LICENSE", "utf8").trim()}\n` }).join("\n----\n\n"))' > "$here/vendor/LICENSE-codemirror.txt"
