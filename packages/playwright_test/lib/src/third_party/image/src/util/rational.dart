// Copied from package:image 4.13.1 (MIT), https://pub.dev/packages/image.
// See LICENSE in this directory. Only imports were rewritten (package:archive
// is replaced by util/_archive_shim.dart).

/// Represents a floating-point number in rational form of [numerator]
/// and [denominator].
class Rational {
  int numerator;
  int denominator;

  Rational(this.numerator, this.denominator);

  void simplify() {
    final d = numerator.gcd(denominator);
    if (d != 0) {
      numerator ~/= d;
      denominator ~/= d;
    }
  }

  int toInt() => denominator == 0 ? 0 : numerator ~/ denominator;

  double toDouble() => denominator == 0 ? 0.0 : numerator / denominator;

  @override
  bool operator ==(Object other) =>
      other is Rational &&
      numerator == other.numerator &&
      denominator == other.denominator;

  @override
  int get hashCode => Object.hash(numerator, denominator);

  @override
  String toString() => '$numerator/$denominator';
}
