const frameBounds = [
  4,
  8,
  12,
  17,
  25,
  33,
  50,
  75,
  100,
  150,
  250,
  400,
  700,
  1000,
  2000,
];
const callBounds = [
  10,
  25,
  50,
  100,
  150,
  250,
  400,
  600,
  1000,
  1500,
  2500,
  4000,
  6000,
  10000,
  30000,
];

int bucket(List<int> bounds, int ms) {
  var i = 0;
  while (i < bounds.length && ms > bounds[i]) {
    i++;
  }
  return i;
}

class CallStats {
  final buckets = List.filled(16, 0);
  int failed = 0;
}

class Summaries {
  Summaries(this.start);
  final double start;
  final frames = <String, List<int>>{};
  final calls = <(String, String), CallStats>{};

  void frame(String scene, int ms) {
    if (frames.length >= 10 && !frames.containsKey(scene)) scene = 'other';
    final counts = frames[scene] ??= List.filled(16, 0);
    counts[bucket(frameBounds, ms)]++;
  }

  void call(String endpoint, String method, int ms, int? status) {
    var key = (endpoint, method.toUpperCase());
    if (calls.length >= 50 && !calls.containsKey(key)) key = ('other', 'OTHER');
    final stats = calls[key] ??= CallStats();
    stats.buckets[bucket(callBounds, ms)]++;
    if (status == null || (status >= 500 && status < 600)) stats.failed++;
  }
}
