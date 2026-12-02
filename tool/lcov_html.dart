// Genera coverage/html/index.html a partir de coverage/lcov.info
// (reemplazo de genhtml para Windows).
// Uso: dart run tool/lcov_html.dart [coverage/lcov.info]
import 'dart:convert';
import 'dart:io';

const criticos = [
  'PagoService.dart',
  'VentaService.dart',
  'AuthService.dart',
  'NotificacionService.dart',
  'ProductoService.dart',
  'LoteService.dart',
];

class FileCov {
  final String path;
  final Map<int, int> hits = {};
  FileCov(this.path);
  int get lf => hits.length;
  int get lh => hits.values.where((h) => h > 0).length;
  double get pct => lf == 0 ? 0 : 100 * lh / lf;
  String get name => path.split('/').last;
}

String esc(String s) => const HtmlEscape().convert(s);

String color(double p) => p >= 90
    ? '#1a7f37'
    : p >= 75
        ? '#9a6700'
        : '#cf222e';

void main(List<String> args) {
  final lcov = File(args.isNotEmpty ? args[0] : 'coverage/lcov.info');
  final files = <FileCov>[];
  FileCov? cur;
  for (final l in lcov.readAsLinesSync()) {
    if (l.startsWith('SF:')) {
      cur = FileCov(l.substring(3).replaceAll(r'\', '/'));
      files.add(cur);
    } else if (l.startsWith('DA:') && cur != null) {
      final p = l.substring(3).split(',');
      cur.hits[int.parse(p[0])] = int.parse(p[1]);
    }
  }
  final servicios = files.where((f) => f.path.contains('/services/')).toList()
    ..sort((a, b) => a.name.compareTo(b.name));
  final tLh = servicios.fold<int>(0, (a, f) => a + f.lh);
  final tLf = servicios.fold<int>(0, (a, f) => a + f.lf);
  final aLh = files.fold<int>(0, (a, f) => a + f.lh);
  final aLf = files.fold<int>(0, (a, f) => a + f.lf);

  final b = StringBuffer()
    ..writeln('<!doctype html><html lang="es"><meta charset="utf-8">'
        '<title>iVenti – Cobertura de servicios</title><style>'
        'body{font:14px/1.45 system-ui,Segoe UI,sans-serif;margin:24px;color:#1f2328}'
        'h1{font-size:20px}h2{font-size:16px;margin-top:32px}'
        'table{border-collapse:collapse;min-width:560px}'
        'td,th{border:1px solid #d0d7de;padding:4px 10px;text-align:right}'
        'td:first-child,th:first-child{text-align:left}th{background:#f6f8fa}'
        '.bar{display:inline-block;height:10px;background:#d0d7de;width:120px;vertical-align:middle}'
        '.bar i{display:block;height:10px}'
        'pre{font:12px/1.4 Consolas,monospace;margin:0}'
        '.src{border:1px solid #d0d7de;overflow:auto;max-height:none}'
        '.ln{display:inline-block;width:44px;color:#6e7781;text-align:right;padding-right:8px}'
        '.hit{background:#dafbe1}.miss{background:#ffebe9}'
        '.tot td{font-weight:600;background:#f6f8fa}small{color:#6e7781}'
        '</style>')
    ..writeln('<h1>iVenti – Cobertura de sentencias (líneas) de la capa de servicios</h1>')
    ..writeln('<small>Fuente: ${esc(lcov.path)} · generado ${DateTime.now().toString().substring(0, 16)}</small>')
    ..writeln('<table><tr><th>Servicio</th><th>Líneas cubiertas</th><th>Totales</th><th>%</th><th></th></tr>');
  for (final f in servicios) {
    b.writeln('<tr><td><a href="#${f.name}">${f.name}</a></td><td>${f.lh}</td><td>${f.lf}</td>'
        '<td style="color:${color(f.pct)}">${f.pct.toStringAsFixed(2)} %</td>'
        '<td><span class="bar"><i style="width:${f.pct.toStringAsFixed(0)}%;background:${color(f.pct)}"></i></span></td></tr>');
  }
  b
    ..writeln('<tr class="tot"><td>Total servicios</td><td>$tLh</td><td>$tLf</td><td>${(100 * tLh / tLf).toStringAsFixed(2)} %</td><td></td></tr>')
    ..writeln('<tr class="tot"><td>Total lib/ (todo el código instrumentado)</td><td>$aLh</td><td>$aLf</td><td>${(100 * aLh / aLf).toStringAsFixed(2)} %</td><td></td></tr></table>');

  for (final f in servicios.where((f) => criticos.contains(f.name))) {
    final src = File(f.path);
    if (!src.existsSync()) continue;
    b.writeln('<h2 id="${f.name}">${f.name} — ${f.lh}/${f.lf} (${f.pct.toStringAsFixed(2)} %)</h2><div class="src"><pre>');
    final lines = src.readAsLinesSync();
    for (var i = 0; i < lines.length; i++) {
      final h = f.hits[i + 1];
      final cls = h == null ? '' : (h > 0 ? 'hit' : 'miss');
      b.writeln('<span class="$cls"><span class="ln">${i + 1}</span>${esc(lines[i])}</span>');
    }
    b.writeln('</pre></div>');
  }
  b.writeln('</html>');
  final out = File('coverage/html/index.html')..createSync(recursive: true);
  out.writeAsStringSync(b.toString());
  stdout.writeln('Reporte: ${out.absolute.path}');
}
