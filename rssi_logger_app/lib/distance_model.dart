// Loads the numpy-trained MLP weights (trained offline in
// model/train_distance_model.py, bundled as a Flutter asset) and runs the
// forward pass on-device. This is the actual trained artifact being used
// live, not re-simulated -- same architecture (2 in -> 16 hidden ReLU ->
// 1 out), same normalization stats saved from training.
import 'dart:convert';
import 'package:flutter/services.dart' show rootBundle;

class DistanceModel {
  late List<List<double>> _w1;
  late List<double> _b1;
  late List<List<double>> _w2;
  late double _b2;
  late List<double> _xMean;
  late List<double> _xStd;
  bool _loaded = false;

  Future<void> load() async {
    final raw = await rootBundle.loadString('assets/distance_model_weights.json');
    final d = jsonDecode(raw);
    _w1 = (d['W1'] as List).map((row) => (row as List).map((v) => (v as num).toDouble()).toList()).toList();
    _b1 = (d['b1'] as List).map((v) => (v as num).toDouble()).toList();
    _w2 = (d['W2'] as List).map((row) => (row as List).map((v) => (v as num).toDouble()).toList()).toList();
    _b2 = (d['b2'][0] as num).toDouble();
    _xMean = (d['x_mean'] as List).map((v) => (v as num).toDouble()).toList();
    _xStd = (d['x_std'] as List).map((v) => (v as num).toDouble()).toList();
    _loaded = true;
  }

  /// Returns estimated distance in meters given a filtered RSSI reading
  /// and its recent variance (same two features the model was trained on).
  double predictDistance(double rssi, double variance) {
    if (!_loaded) return double.nan;
    final x0 = (rssi - _xMean[0]) / _xStd[0];
    final x1 = (variance - _xMean[1]) / _xStd[1];

    final hidden = List.filled(_b1.length, 0.0);
    for (var j = 0; j < _b1.length; j++) {
      final z = x0 * _w1[0][j] + x1 * _w1[1][j] + _b1[j];
      hidden[j] = z > 0 ? z : 0.0; // ReLU
    }
    var out = _b2;
    for (var j = 0; j < hidden.length; j++) {
      out += hidden[j] * _w2[j][0];
    }
    return out;
  }
}

