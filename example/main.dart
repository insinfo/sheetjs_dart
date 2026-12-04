// Exemplo: lê a planilha de amostra, mostra um resumo, edita e grava.
// Uso: dart run example/main.dart [arquivo.ods]
import 'package:sheetjs_dart/io.dart';

void main(List<String> args) {
  final path = args.isNotEmpty ? args[0] : 'test/fixtures/amostra.ods';

  // 1) leitura no modelo do SheetJS
  final wb = readFile(path);
  for (final name in wb.sheetNames) {
    final ws = wb.sheets[name]!;
    print('$name: ${ws.refString}, ${ws.cells.length} células, ${ws.merges.length} mesclagens');
  }
  final dados = XLSX.utils.sheetToJson(wb.sheets['Produtos'], header: 1, raw: false);
  print('Produtos, 3 primeiras linhas: ${dados.take(3).toList()}');

  // 2) conversões
  writeFile(wb, 'saida.xlsx');
  writeFile(wb, 'saida.csv'); // primeira planilha

  // 3) edição no lugar, preservando estilos e o resto do pacote
  final doc = openOds(path);
  final s = doc.sheet('Produtos')!;
  print('A2 antes: ${s.getValue('A2')}');
  s.setValue('A2', 'CONCLUÍDO');
  s.appendRow(['P-099', 'Produto novo', 9.9]);
  saveOds(doc, 'saida-editada.ods');
  print('A2 depois: ${openOds('saida-editada.ods').sheet('Produtos')!.getValue('A2')}');
}
