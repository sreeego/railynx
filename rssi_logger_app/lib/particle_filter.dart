import 'dart:math';

class CoachParticleFilter {
  final int particleCount;
  final double coachSpacingMeters;
  final double processNoiseMeters;
  final double resampleThreshold;

  final Random _random = Random();

  List<_Particle> _particles = [];
  List<String> _coachIds = [];

  double _position = 0.0;
  double _confidence = 0.0;

  CoachParticleFilter({
    this.particleCount = 300,
    this.coachSpacingMeters = 24.0,
    this.processNoiseMeters = 0.75,
    this.resampleThreshold = 0.5,
  });

  double get positionMeters => _position;

  double get confidence => _confidence;

  bool get initialized => _particles.isNotEmpty;

  List<String> get coachIds => List.unmodifiable(_coachIds);

  Map<String, double> get coachPosterior {
    if (_particles.isEmpty || _coachIds.isEmpty) {
      return {};
    }

    final probabilities =
        List<double>.filled(_coachIds.length, 0.0);

    for (final particle in _particles) {
      final index =
          _nearestCoachIndex(particle.position);

      probabilities[index] += particle.weight;
    }

    final total =
        probabilities.fold(0.0, (a, b) => a + b);

    if (total <= 0) {
      final uniform =
          1.0 / _coachIds.length;

      return {
        for (var i = 0; i < _coachIds.length; i++)
          _coachIds[i]: uniform,
      };
    }

    return {
      for (var i = 0; i < _coachIds.length; i++)
        _coachIds[i]: probabilities[i] / total,
    };
  }

  String? get estimatedCoach {
    if (_coachIds.isEmpty) return null;

    final posterior = coachPosterior;

    if (posterior.isEmpty) return null;

    var best = _coachIds.first;

    for (final coach in _coachIds) {
      if ((posterior[coach] ?? 0.0) >
          (posterior[best] ?? 0.0)) {
        best = coach;
      }
    }

    return best;
  }

  void reset() {
    _particles = [];
    _coachIds = [];
    _position = 0.0;
    _confidence = 0.0;
  }

  void update({
    required Map<String, double> posterior,
    required double displacementMeters,
  }) {
    if (posterior.isEmpty) return;

    final newCoachIds =
        posterior.keys.toList()..sort();

    final coachSetChanged =
        _coachIds.length != newCoachIds.length ||
        !_coachIds.asMap().entries.every(
          (entry) => entry.value == newCoachIds[entry.key],
        );

    if (coachSetChanged) {
      _coachIds = newCoachIds;
      _particles = [];
    }

    if (_particles.isEmpty) {
      _initialize(_observationMean(posterior));
    }

    for (final particle in _particles) {
      particle.position +=
          displacementMeters +
          _gaussianNoise(processNoiseMeters);
    }

    var weightSum = 0.0;

    for (final particle in _particles) {
      final index =
          _nearestCoachIndex(particle.position);

      final coachId = _coachIds[index];

      final likelihood =
          max(posterior[coachId] ?? 1e-6, 1e-6);

      particle.weight *= likelihood;
      weightSum += particle.weight;
    }

    if (weightSum <= 0 ||
        !weightSum.isFinite) {
      final uniform =
          1.0 / _particles.length;

      for (final particle in _particles) {
        particle.weight = uniform;
      }
    } else {
      for (final particle in _particles) {
        particle.weight /= weightSum;
      }
    }

    _position = _weightedMean();

    _confidence = _estimateConfidence();

    final effectiveSampleSize =
        _effectiveSampleSize();

    if (effectiveSampleSize <
        particleCount * resampleThreshold) {
      _systematicResample();
    }
  }

  double _observationMean(
    Map<String, double> posterior,
  ) {
    var weightedIndex = 0.0;
    var totalWeight = 0.0;

    for (var i = 0;
        i < _coachIds.length;
        i++) {
      final probability =
          posterior[_coachIds[i]] ?? 0.0;

      weightedIndex += i * probability;
      totalWeight += probability;
    }

    if (totalWeight <= 0) return 0.0;

    return weightedIndex / totalWeight;
  }

  void _initialize(double observationMean) {
    _particles = List.generate(
      particleCount,
      (_) => _Particle(
        position:
            observationMean * coachSpacingMeters +
                _gaussianNoise(
                  coachSpacingMeters * 0.35,
                ),
        weight: 1.0 / particleCount,
      ),
    );

    _position =
        observationMean * coachSpacingMeters;
  }

  int _nearestCoachIndex(double position) {
    final raw =
        (position / coachSpacingMeters).round();

    return raw
        .clamp(0, _coachIds.length - 1)
        .toInt();
  }

  double _weightedMean() {
    var weightedPosition = 0.0;
    var totalWeight = 0.0;

    for (final particle in _particles) {
      weightedPosition +=
          particle.position * particle.weight;

      totalWeight += particle.weight;
    }

    if (totalWeight <= 0) {
      return _position;
    }

    return weightedPosition / totalWeight;
  }

  double _estimateConfidence() {
    if (_particles.isEmpty ||
        _coachIds.isEmpty) {
      return 0.0;
    }

    final probabilities =
        coachPosterior.values;

    if (probabilities.isEmpty) {
      return 0.0;
    }

    return probabilities.reduce(max).clamp(0.0, 1.0);
  }

  double _effectiveSampleSize() {
    var sumSquares = 0.0;

    for (final particle in _particles) {
      sumSquares +=
          particle.weight * particle.weight;
    }

    if (sumSquares <= 0) return 0.0;

    return 1.0 / sumSquares;
  }

  void _systematicResample() {
    final n = _particles.length;

    if (n == 0) return;

    final cumulative =
        List<double>.filled(n, 0.0);

    cumulative[0] =
        _particles[0].weight;

    for (var i = 1; i < n; i++) {
      cumulative[i] =
          cumulative[i - 1] +
              _particles[i].weight;
    }

    final newParticles =
        <_Particle>[];

    final step = 1.0 / n;

    var u =
        _random.nextDouble() * step;

    var index = 0;

    for (var i = 0; i < n; i++) {
      while (index < n - 1 &&
          u > cumulative[index]) {
        index++;
      }

      newParticles.add(
        _Particle(
          position:
              _particles[index].position,
          weight: step,
        ),
      );

      u += step;
    }

    _particles = newParticles;
  }

  double _gaussianNoise(double stdDev) {
    if (stdDev <= 0) return 0.0;

    final u1 =
        max(_random.nextDouble(), 1e-12);

    final u2 =
        _random.nextDouble();

    final z =
        sqrt(-2.0 * log(u1)) *
            cos(2.0 * pi * u2);

    return z * stdDev;
  }
}

class _Particle {
  double position;
  double weight;

  _Particle({
    required this.position,
    required this.weight,
  });
}
