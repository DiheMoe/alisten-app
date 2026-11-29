// 把性能基准打出的 `PERF {...}` 行列成表，耗时单位为毫秒。
// 用法：dart run tool/perf_summary.dart <日志>...
import 'dart:convert';
import 'dart:io';

void main(List<String> files) {
  if (files.isEmpty) {
    stderr.writeln('usage: dart run tool/perf_summary.dart <log>...');
    exit(64);
  }
  for (final path in files) {
    stdout
      ..writeln('## $path')
      ..writeln(
        '| scenario | frames/s | build avg | build p90 | build p99 | '
        'raster avg | raster p90 | raster p99 | raster max | over budget |',
      )
      ..writeln('|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|');
    for (final line in File(path).readAsLinesSync()) {
      final at = line.indexOf('PERF {');
      if (at < 0) continue;
      final row = jsonDecode(line.substring(at + 5)) as Map<String, Object?>;
      final build = row['build']! as Map<String, Object?>;
      final raster = row['raster']! as Map<String, Object?>;
      final frames = row['frames']! as int;
      final seconds = row['seconds']! as num;
      String ms(Map<String, Object?> stats, String key) =>
          (stats[key] as num?)?.toStringAsFixed(1) ?? '-';
      stdout.writeln(
        '| ${row['scenario']} | ${(frames / seconds).toStringAsFixed(1)} | '
        '${ms(build, 'avg')} | ${ms(build, 'p90')} | ${ms(build, 'p99')} | '
        '${ms(raster, 'avg')} | ${ms(raster, 'p90')} | ${ms(raster, 'p99')} | '
        '${ms(raster, 'max')} | ${row['over_budget']} |',
      );
    }
    stdout.writeln();
  }
}
