// Adaptive RSSI filter -- variance-gated exponential smoothing.
// Same tuned defaults as localization/adaptive_filter.py.

class AdaptiveRssiFilter {
  final int window;
  final double varThreshold;
  final double alphaStable;
  final double alphaUnstable;

  final List<double> _hist = [];
  double? _filtered;

  AdaptiveRssiFilter({
    this.window = 8,
    this.varThreshold = 5.0,
    this.alphaStable = 0.25,
    this.alphaUnstable = 0.6,
  });

  double update(double rawRssi) {
    _hist.add(rawRssi);
    if (_hist.length > window) _hist.removeAt(0);

    final variance = _hist.length > 1 ? _variance(_hist) : 0.0;
    final alpha = variance > varThreshold ? alphaUnstable : alphaStable;

    _filtered = _filtered == null ? rawRssi : alpha * rawRssi + (1 - alpha) * _filtered!;
    return _filtered!;
  }

  double get variance => _hist.length > 1 ? _variance(_hist) : 0.0;

  static double _variance(List<double> xs) {
    final mean = xs.reduce((a, b) => a + b) / xs.length;
    return xs.map((x) => (x - mean) * (x - mean)).reduce((a, b) => a + b) / xs.length;
  }
}

