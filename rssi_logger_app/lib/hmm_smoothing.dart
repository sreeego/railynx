import 'dart:math';

class HmmSmoother {
  int _n = 0;
  List<List<double>> _logA = [];

  final double stayProb;
  final double adjacentProb;

  double _lastConfidence = 0.0;

  HmmSmoother({
    this.stayProb = 0.85,
    this.adjacentProb = 0.075,
  });

  double get lastConfidence => _lastConfidence;

  void reset() {
    _n = 0;
    _logA = [];
    _lastConfidence = 0.0;
  }

  void _rebuildFor(int n) {
    if (n == _n) return;

    _n = n;

    final transition =
        List.generate(n, (_) => List.filled(n, 0.0));

    for (var i = 0; i < n; i++) {
      transition[i][i] = stayProb;

      if (i - 1 >= 0) {
        transition[i][i - 1] = adjacentProb;
      }

      if (i + 1 < n) {
        transition[i][i + 1] = adjacentProb;
      }

      final rowSum =
          transition[i].fold(0.0, (a, b) => a + b);

      if (rowSum > 0) {
        for (var j = 0; j < n; j++) {
          transition[i][j] /= rowSum;
        }
      }
    }

    _logA = transition.map(
      (row) => row
          .map((v) => log(max(v, 1e-12)))
          .toList(),
    ).toList();
  }

  List<String> decode(
    List<Map<String, double>> emissions,
    List<String> coachOrder,
  ) {
    if (coachOrder.isEmpty || emissions.isEmpty) {
      _lastConfidence = 0.0;
      return [];
    }

    final n = coachOrder.length;

    _rebuildFor(n);

    final tCount = emissions.length;

    final logEmissions = emissions.map((emission) {
      return coachOrder.map(
        (coach) => log(
          max(emission[coach] ?? 1e-9, 1e-12),
        ),
      ).toList();
    }).toList();

    final delta =
        List.generate(tCount, (_) => List.filled(n, 0.0));

    final psi =
        List.generate(tCount, (_) => List.filled(n, 0));

    final initial = log(1.0 / n);

    for (var j = 0; j < n; j++) {
      delta[0][j] =
          initial + logEmissions[0][j];
    }

    for (var t = 1; t < tCount; t++) {
      for (var j = 0; j < n; j++) {
        var best = -double.infinity;
        var bestIndex = 0;

        for (var i = 0; i < n; i++) {
          final score =
              delta[t - 1][i] + _logA[i][j];

          if (score > best) {
            best = score;
            bestIndex = i;
          }
        }

        psi[t][j] = bestIndex;
        delta[t][j] =
            best + logEmissions[t][j];
      }
    }

    // Convert the final Viterbi scores into a normalized
    // confidence distribution.
    final finalScores = delta[tCount - 1];

    final maxScore = finalScores.reduce(max);

    final normalized = finalScores
        .map((score) => exp(score - maxScore))
        .toList();

    final normalizedSum =
        normalized.fold(0.0, (a, b) => a + b);

    _lastConfidence = normalizedSum > 0
        ? normalized.reduce(max) / normalizedSum
        : 0.0;

    var bestLast = 0;

    for (var j = 1; j < n; j++) {
      if (finalScores[j] >
          finalScores[bestLast]) {
        bestLast = j;
      }
    }

    final path =
        List.filled(tCount, 0);

    path[tCount - 1] = bestLast;

    for (var t = tCount - 2; t >= 0; t--) {
      path[t] =
          psi[t + 1][path[t + 1]];
    }

    return path
        .map((index) => coachOrder[index])
        .toList();
  }
}
