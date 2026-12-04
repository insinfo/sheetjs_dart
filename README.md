# sheetjs_dart

[![CI](https://github.com/insinfo/sheetjs_dart/actions/workflows/ci.yml/badge.svg)](https://github.com/insinfo/sheetjs_dart/actions/workflows/ci.yml)

Port em Dart puro do [SheetJS](https://git.sheetjs.com/sheetjs/sheetjs) 0.20.3 (Community Edition) para ler e gravar planilhas. Inclui também um editor de ODS que altera o arquivo no lugar, sem reconstruí-lo.

- **Sem dependências.** O `pubspec.yaml` não declara nenhum pacote. ZIP (inflate/deflate), CRC-32, XML e a formatação de números (SSF) foram escritos aqui.
- **Roda em qualquer plataforma Dart** (VM, AOT, Flutter e web). Só `lib/io.dart` usa `dart:io`.
- **Compatível com o SheetJS.** A leitura é comparada célula a célula com o SheetJS original (tipo, valor, texto exibido, fórmula, formato, link, comentário, mesclagens, `!ref` e `sheet_to_csv`).

## Formatos

| Formato | Leitura | Escrita | Observações |
|---|---|---|---|
| XLSX / XLSM | sim | sim | fórmulas (inclusive compartilhadas e matriciais), estilos numéricos, mesclagens, links, comentários, nomes definidos, autofiltro, 1904 |
| ODS | sim | sim | também edição no lugar com `OdsDocument` |
| FODS (ODS em XML plano) | sim | sim | |
| CSV / TXT | sim | sim | detecção de separador, números e datas como no SheetJS; TXT em UTF-16LE |
| HTML (tabela) | sim | sim | `data-t`, `data-v`, `data-z`, `colspan` e `rowspan` |
| XLS, XLSB, Numbers… | não | não | formatos binários (CFB/BIFF) geram erro |

## Uso

```dart
import 'package:sheetjs_dart/io.dart'; // readFile/writeFile; na web use package:sheetjs_dart/sheetjs_dart.dart

void main() {
  final wb = readFile('planilha.ods');
  final ws = wb.sheets[wb.sheetNames.first]!;

  // como XLSX.utils.sheet_to_json
  final linhas = XLSX.utils.sheetToJson(ws);              // List<Map>
  final matriz = XLSX.utils.sheetToJson(ws, header: 1);   // List<List>
  print(XLSX.utils.sheetToCsv(ws));

  // célula a célula (modelo denso, como "!data")
  final c = ws['B2'];               // Cell? com t, v, w, f, z, l, c...
  print('${c?.t} ${c?.v} ${c?.w}');

  // criar e gravar
  final novo = XLSX.utils.aoaToSheet([
    ['Nome', 'Valor'],
    ['a', 1],
    ['b', 2.5],
  ]);
  final out = XLSX.utils.bookNew(novo, 'Dados');
  writeFile(out, 'saida.xlsx');                   // formato pela extensão
  writeFile(out, 'saida.ods');
}
```

### Editar um ODS mantendo tudo o que não foi alterado

`XLSX.read` + `XLSX.write` reconstrói o arquivo e só guarda o que o modelo do SheetJS representa. `OdsDocument` faz outra coisa: altera o `content.xml` e preserva o restante, como estilos, colunas, imagens, configurações, macros e as entradas do ZIP que não mudaram (copiadas byte a byte, sem recomprimir).

```dart
import 'package:sheetjs_dart/io.dart';

void main() {
  final doc = openOds('planilha.ods');
  final s = doc.sheet('Dados')!;

  print(s.getValue('A2'));                     // String, num, bool, DateTime, Duration
  s.setValue('A2', 'CONCLUÍDO');               // mantém o estilo da célula
  s.setValue('D2', DateTime.utc(2024, 3, 15)); // data com o formato do estilo
  s.setFormula('M2', 'B2*2', cachedValue: 10); // fórmula no estilo A1
  s.setComment('A2', 'revisado', author: 'Equipe');
  s.setHyperlink('B2', 'https://exemplo.com');
  s.appendRow(['nova', 'linha', 3]);
  s.insertRows(10, 2);
  s.deleteRows(20, 1);
  s.merge('A30:C31');

  final nova = doc.addSheet('Resumo');
  nova.addRows([['Total', 123]]);
  doc.sheet('Telefones')!.name = 'Fones';

  saveOds(doc, 'planilha-editada.ods');
}
```

Linhas e colunas repetidas (`table:number-rows-repeated`, comuns em arquivos do LibreOffice com mais de 1 milhão de linhas vazias) não são expandidas. A edição divide só o trecho necessário.

## Equivalência com a API do SheetJS

| SheetJS (JS) | sheetjs_dart |
|---|---|
| `XLSX.read(data, opts)` | `XLSX.read(bytesOuString, ReadOptions(...))` |
| `XLSX.readFile(path)` | `readFile(path)` (`io.dart`) |
| `XLSX.write(wb, {bookType, type:'buffer'})` | `XLSX.write(wb, WriteOptions(bookType: BookType.ods))` → `Uint8List` |
| `XLSX.writeFile(wb, path)` | `writeFile(wb, path)` (`io.dart`) |
| `wb.SheetNames` / `wb.Sheets[n]` | `wb.sheetNames` / `wb.sheets[n]` |
| `wb.Workbook.Names` / `.Sheets[i].Hidden` | `wb.workbook.names` / `wb.workbook.sheets[i].hidden` |
| `ws['!ref']`, `ws['!merges']`, `ws['!cols']`, `ws['!rows']` | `ws.refString` / `ws.ref`, `ws.merges`, `ws.cols`, `ws.rows` |
| `ws['!data'][r][c]` / `ws['A1']` | `ws.cellAt(r, c)` / `ws['A1']` |
| `cell.t` (`'b' 'n' 's' 'd' 'e' 'z'`) | `cell.t` (`CellType.b` …; `cell.t.code` devolve a letra) |
| `cell.v`, `w`, `f`, `F`, `z`, `l`, `c` | mesmos nomes |
| `utils.encode_cell` / `decode_range` … | `encodeCell`, `decodeRange` … (também em `XLSX.utils`) |
| `utils.book_new` / `book_append_sheet` | `bookNew` / `bookAppendSheet` |
| `utils.aoa_to_sheet` / `sheet_add_aoa` | `aoaToSheet` / `sheetAddAoa` |
| `utils.json_to_sheet` / `sheet_add_json` | `jsonToSheet` / `sheetAddJson` |
| `utils.sheet_to_json` | `sheetToJson` (+ `sheetToRows`, `sheetToMaps` tipados) |
| `utils.sheet_to_csv` / `sheet_to_txt` / `sheet_to_html` / `sheet_to_formulae` | `sheetToCsv` / `sheetToTxt` / `sheetToHtml` / `sheetToFormulae` |
| `utils.format_cell` | `formatCell` |
| `utils.cell_set_number_format` / `cell_set_hyperlink` / `cell_add_comment` / `sheet_set_array_formula` | `cellSetNumberFormat` / `cellSetHyperlink` / `cellAddComment` / `sheetSetArrayFormula` |
| `XLSX.SSF.format(fmt, v)` | `SSF.format(fmt, v)` |
| opções `cellDates`, `cellNF`, `cellText`, `cellFormula`, `sheetRows`, `sheets`, `dateNF`, `raw`, `FS` | `ReadOptions(cellDates: …, cellNF: …, …, fs: …)` |
| opções `bookType`, `compression`, `bookSST`, `FS`, `RS` | `WriteOptions(bookType: …, compression: …, bookSST: …, fs: …, rs: …)` |

Datas: `DateTime` é tratado como horário de parede em UTC (`DateTime.utc`), que é o equivalente a rodar o SheetJS com `TZ=UTC`. `datenum` e `numdate` seguem o SheetJS, inclusive o bug do ano 1900 e o sistema de 1904.

## Diferenças em relação ao SheetJS

O port reproduz o comportamento do original, com estas exceções deliberadas, todas em casos em que o SheetJS 0.20.3 dá um resultado incorreto:

1. **Fórmulas ODS com coluna inteira ou planilha com `$`.** `of:=COUNTIF([.L:.L];[$Produtos.A5])` vira `COUNTIF(L:L,Produtos!A5)`. O SheetJS deixa `COUNTIF([.L:.L],[Produtos.A5])`, que o Excel não aceita. O port usa um tokenizador que respeita textos entre aspas; o SheetJS também troca `;` por `,` dentro deles (`" ; "` vira `" , "`).
2. **Nomes definidos ODS.** `$Pedidos.$A$6:.$M$4613` vira `Pedidos!$A$6:$M$4613`. O SheetJS perde o `$` antes de `:` e gera `$A6`.
3. **`number:textual="false"`.** O port interpreta o atributo como booleano. O SheetJS o trata como verdadeiro, e um mês `mm` vira `mmmm` ao reler um ODS gravado por ele mesmo.
4. **CSV em bytes sem BOM.** O port decodifica como UTF-8 (com recuo para cp1252 se não for UTF-8 válido). O SheetJS trata os bytes como latin1 (`Â»` no lugar de `»`).
5. **Célula ODS com `office:string-value` e sem `text:p`.** O port a mantém como texto, sem transformá-la em stub.
6. **Mesclagem de células vazias em ODS.** O LibreOffice grava a âncora autofechada (`<table:table-cell table:number-columns-spanned="3" …/>`). O SheetJS ignora essa mesclagem; o port a lê.
7. **Fórmulas matriciais ODS.** O SheetJS não zera a lista de matrizes entre planilhas, e uma célula sem fórmula de outra planilha, na mesma posição, herda o `F`. O port a zera a cada planilha.
8. **Funções de data e hora.**
   - `numdate(v)` com `60 <= v < 61` (o falso 29/02/1900) devolve 01/03/1900 mais a fração. O JS devolve o próprio número, e em Dart o retorno precisa ser `DateTime`.
   - `parseIsoDuration` devolve `null` onde o JS lança exceção.
   - `parseIsoDate` aceita só os padrões do SheetJS e ISO com `Z` ou `±HH:MM`. Não aceita os formatos livres do `Date.parse` do V8.

A formatação de números (`SSF`) é idêntica à do `xlsx.full.min.js` 0.20.3 em 377.713 casos de teste e em mais 5,5 milhões de casos aleatórios. Isso vale inclusive para o arredondamento sem tratamento de sinal: `SSF.format('0.00', -0.125)` dá `-0.12`.

Não portado: formatos binários (XLS/BIFF, XLSB, Numbers, Lotus, etc.), estilos de célula além do formato numérico (`cellStyles`), gráficos e VBA (no XLSX).

## Desempenho

Amostra `test/fixtures/amostra.ods` (dados fictícios, veja abaixo): 0,8 MB compactado e `content.xml` de 14 MB, com 5 planilhas e cerca de 86 mil células, declaradas com 1.048.576 linhas (as vazias como linhas repetidas). Melhor de 5 execuções, Windows 11, Dart 3.6 AOT e Node 22:

| Operação | sheetjs_dart (AOT) | SheetJS 0.20.3 (Node 22) |
|---|---:|---:|
| ler ODS | 581 ms | 2251 ms |
| gravar XLSX | 166 ms | 219 ms |
| ler XLSX | 182 ms | 471 ms |
| gravar ODS | 296 ms | 397 ms |
| ler o ODS gerado | 428 ms | 1946 ms |
| `sheetToJson` (5 planilhas) | 19 ms | 60 ms |
| `sheetToCsv` (5 planilhas) | 12 ms | 41 ms |
| `OdsDocument.open` | 389 ms | não existe |
| `OdsDocument`: editar 1 célula e salvar | 244 ms | não existe |

Em JIT (`dart run`), os tempos são parecidos. Para reproduzir: `dart run tool/bench.dart` ou `dart compile exe tool/bench.dart`.

Pontos que ajudam no desempenho:
- leitura de XML em uma passada, sem árvore e sem RegExp;
- modelo denso;
- linhas repetidas mantidas compactas;
- inflate por tabelas;
- cópia bruta das entradas do ZIP não alteradas;
- cache dos formatos numéricos já compilados.

## Testes

Os testes não usam `package:test`, para manter zero dependências. Cada arquivo roda sozinho:

```sh
dart run test/compat_test.dart     # leitura idêntica ao SheetJS (referências em test/fixtures/ref)
dart run test/ods_edit_test.dart   # edição de ODS
dart run test/utils_test.dart      # utils e ida e volta em todos os formatos
dart run test/ssf_test.dart        # formatação de números contra o SSF do SheetJS
dart run test/zip_test.dart        # inflate/deflate/zip
```

### Fixtures

Todas as planilhas de teste são fictícias e geradas por código:

- `tool/gen_amostra.dart` gera `test/fixtures/amostra.ods` e `test/fixtures/dados.csv` (determinístico: o CI confere que os arquivos versionados batem com o gerador). A amostra reproduz o que o LibreOffice grava na prática: linhas e colunas repetidas, estilos de data/hora/moeda/percentual/texto, mapas condicionais, mesclagens (inclusive vazias), fórmulas, erros, validação por lista, nomes definidos, autofiltro, comentários, links, imagem, planilha oculta e os casos de espaço em branco do `text:p`.
- `tool/gen_fixtures.sh` roda o gerador e o SheetJS original para criar `test/fixtures/amostra_sheetjs.{ods,fods,xlsx}` e as referências em `test/fixtures/ref/` (não versionadas):

```sh
curl -sSfLO https://cdn.sheetjs.com/xlsx-0.20.3/xlsx-0.20.3.tgz && tar xzf xlsx-0.20.3.tgz
SHEETJS_LIB=$PWD/package/dist/xlsx.full.min.js sh tool/gen_fixtures.sh
```

Com `SHEETJS_LIB` definido, `utils_test` também confirma que o SheetJS lê os XLSX, ODS e FODS gerados pelo port. `tool/web_smoke.dart` roda o essencial compilado com dart2js no Node.

### CI

`.github/workflows/ci.yml` roda, em Linux (Dart estável e 3.6.2) e Windows: análise estática com `--fatal-infos`, geração das fixtures e das referências com o SheetJS 0.20.3 oficial (hash conferido), todos os testes, o teste de fumaça na web, a CLI e o exemplo em AOT e o benchmark (no resumo da execução).

## Licença e atribuição

Este pacote é um trabalho derivado do SheetJS Community Edition, © SheetJS LLC, distribuído sob a [Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0). O código foi traduzido para Dart e reestruturado (leitores sem RegExp, ZIP próprio, editor de ODS). Os nomes de funções e o modelo de dados seguem o original.
