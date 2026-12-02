import 'dart:math';

class BayesianCoachLocalizer {
  final double temperature;
  final double motionDecay;

  Map<String, double> posterior = {};

  BayesianCoachLocalizer({
    this.temperature = 2.0,
    this.motionDecay = 0.7,
  });

  void reset() {
    posterior = {};
  }

  void _ensureCoachKnown(String id) {
    if (posterior.containsKey(id)) return;

    final n = posterior.length + 1;
    posterior[id] = 1.0 / n;

    if (n > 1) {
      final scale = (n - 1) / n;
      posterior.updateAll(
        (k, v) => k == id ? v : v * scale,
      );
    }
  }

  Map<String, double> update(Map<String, double> filteredRssi) {
    if (filteredRssi.isEmpty) return posterior;

    for (final id in filteredRssi.keys) {
      _ensureCoachKnown(id);
    }

    final maxR = filteredRssi.values.reduce(max);

    final likelihood = <String, double>{
      for (final e in filteredRssi.entries)
        e.key: exp((e.value - maxR) / temperature),
    };

    final unnorm = <String, double>{
      for (final id in posterior.keys)
        id: (likelihood[id] ?? 1e-6) * posterior[id]!,
    };

    final sum = unnorm.values.fold(0.0, (a, b) => a + b);

    var post = sum > 0
        ? {
            for (final e in unnorm.entries)
              e.key: e.value / sum,
          }
        : {
            for (final id in posterior.keys)
              id: 1.0 / posterior.length,
          };

    final uniform = 1.0 / post.length;

    post = {
      for (final e in post.entries)
        e.key: motionDecay * e.value +
            (1.0 - motionDecay) * uniform,
    };

    final total = post.values.fold(0.0, (a, b) => a + b);

    posterior = {
      for (final e in post.entries)
        e.key: e.value / total,
    };

    return posterior;
  }

  double get confidence {
    if (posterior.isEmpty) return 0.0;
    return posterior.values.reduce(max);
  }

  String? get estimatedCoach {
    if (posterior.isEmpty) return null;

    var best = posterior.keys.first;

    for (final e in posterior.entries) {
      if (e.value > posterior[best]!) {
        best = e.key;
      }
    }

    return best;
  }

  List<String> get sortedCoachIds {
    return posterior.keys.toList()..sort();
  }
}
