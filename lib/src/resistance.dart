/// Reads a resistance the way people write one: `220`, `4.7k`, `4k7`, `1M`,
/// `2R2`, `10 kΩ`. Returns ohms, or null if there is no number in it.
///
/// Part of the format because a `.pdl` property default and a `.cdl` property
/// value are both written this way, and a tool reading either has to agree
/// with the simulator on what `4k7` means.
double? parseResistance(String input) {
  var str = input.trim().toUpperCase();
  if (str.isEmpty) return null;

  var multiplier = 1.0;

  // Convert comma to dot for parsing
  str = str.replaceAll(',', '.');

  if (str.endsWith('K') || str.contains('K')) {
    multiplier = 1000.0;
    if (str.contains('.')) {
      str = str.replaceAll('K', '');
    } else {
      str = str.replaceFirst('K', '.');
    }
  } else if (str.endsWith('M') || str.contains('M')) {
    multiplier = 1000000.0;
    if (str.contains('.')) {
      str = str.replaceAll('M', '');
    } else {
      str = str.replaceFirst('M', '.');
    }
  } else if (str.contains('R')) {
    if (str.contains('.')) {
      str = str.replaceAll('R', '');
    } else {
      str = str.replaceFirst('R', '.');
    }
  }

  // Clean up any remaining letters (like Ohm symbol, etc)
  str = str.replaceAll(RegExp(r'[^0-9\.]'), '');

  if (str.endsWith('.')) {
    str = str.substring(0, str.length - 1);
  }

  final val = double.tryParse(str);
  if (val == null) return null;
  return val * multiplier;
}
