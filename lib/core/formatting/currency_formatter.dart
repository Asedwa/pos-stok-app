/// Rounds [amount] to 2 decimal places for TRY currency calculations.
double roundMoney(double amount) {
  return (amount * 100).round() / 100.0;
}

/// Formats [amount] in Turkish Lira using a comma decimal separator and ` ₺` suffix.
String formatTry(double amount) {
  final formatted = roundMoney(amount).toStringAsFixed(2).replaceAll('.', ',');
  return '$formatted ₺';
}
