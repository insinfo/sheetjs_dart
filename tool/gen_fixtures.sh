#!/usr/bin/env sh
# Regenera as fixtures fictícias e as referências do SheetJS original.
# Uso: SHEETJS_LIB=/caminho/xlsx.full.min.js sh tool/gen_fixtures.sh
#   (xlsx.full.min.js do SheetJS 0.20.3: https://cdn.sheetjs.com/xlsx-0.20.3/package/dist/xlsx.full.min.js)
set -e
: "${SHEETJS_LIB:?defina SHEETJS_LIB com o caminho do xlsx.full.min.js}"
export TZ=UTC
F=test/fixtures
R=$F/ref
mkdir -p "$R"
dart run tool/gen_amostra.dart
# arquivos gravados pelo próprio SheetJS a partir da amostra
node -e '
const X = require(process.argv[1]); const fs = require("fs");
const wb = X.read(fs.readFileSync(process.argv[2]));
for (const t of ["xlsx", "ods", "fods"]) fs.writeFileSync(process.argv[3] + "." + t, X.write(wb, { type: "buffer", bookType: t, compression: true }));
' "$SHEETJS_LIB" "$F/amostra.ods" "$F/amostra_sheetjs" 2>/dev/null
node tool/ref_sheetjs.js "$SHEETJS_LIB" "$F/amostra.ods" "$R/amostra.ods.json" 2>/dev/null
node tool/ref_sheetjs.js "$SHEETJS_LIB" "$F/amostra.ods" "$R/amostra.ods.cellnf.json" '{"cellNF":true,"cellDates":true}' 2>/dev/null
for t in ods fods xlsx; do
  node tool/ref_sheetjs.js "$SHEETJS_LIB" "$F/amostra_sheetjs.$t" "$R/amostra_sheetjs.$t.json" 2>/dev/null
done
node tool/ref_sheetjs.js "$SHEETJS_LIB" "$F/dados.csv" "$R/dados.csv.json" '{"type":"string"}'
