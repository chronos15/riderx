import 'package:flutter/services.dart';

class TaxDocumentUtils {
  const TaxDocumentUtils._();

  static String digits(String? value) =>
      (value ?? '').replaceAll(RegExp(r'\D'), '');

  static bool isValid(String? value) {
    final normalized = digits(value);
    if (normalized.length == 11) return isValidCpf(normalized);
    if (normalized.length == 14) return isValidCnpj(normalized);
    return false;
  }

  static bool isValidCpf(String? value) {
    final cpf = digits(value);
    if (cpf.length != 11 || RegExp(r'^(\d)\1{10}$').hasMatch(cpf)) {
      return false;
    }

    int calculateDigit(int length, int initialWeight) {
      var sum = 0;
      var weight = initialWeight;
      for (var index = 0; index < length; index++) {
        sum += int.parse(cpf[index]) * weight--;
      }
      final remainder = (sum * 10) % 11;
      return remainder == 10 ? 0 : remainder;
    }

    return calculateDigit(9, 10) == int.parse(cpf[9]) &&
        calculateDigit(10, 11) == int.parse(cpf[10]);
  }

  static bool isValidCnpj(String? value) {
    final cnpj = digits(value);
    if (cnpj.length != 14 || RegExp(r'^(\d)\1{13}$').hasMatch(cnpj)) {
      return false;
    }

    int calculateDigit(int length, List<int> weights) {
      var sum = 0;
      for (var index = 0; index < length; index++) {
        sum += int.parse(cnpj[index]) * weights[index];
      }
      final remainder = sum % 11;
      return remainder < 2 ? 0 : 11 - remainder;
    }

    const firstWeights = <int>[5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2];
    const secondWeights = <int>[6, 5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2];

    return calculateDigit(12, firstWeights) == int.parse(cnpj[12]) &&
        calculateDigit(13, secondWeights) == int.parse(cnpj[13]);
  }

  static String format(String? value) {
    final normalized = digits(value);
    if (normalized.length <= 11) return _formatCpf(normalized);
    final limited = normalized.length > 14
        ? normalized.substring(0, 14)
        : normalized;
    return _formatCnpj(limited);
  }

  static String type(String? value) => digits(value).length == 14 ? 'CNPJ' : 'CPF';

  static String _formatCpf(String value) {
    final buffer = StringBuffer();
    for (var index = 0; index < value.length && index < 11; index++) {
      if (index == 3 || index == 6) buffer.write('.');
      if (index == 9) buffer.write('-');
      buffer.write(value[index]);
    }
    return buffer.toString();
  }

  static String _formatCnpj(String value) {
    final buffer = StringBuffer();
    for (var index = 0; index < value.length && index < 14; index++) {
      if (index == 2 || index == 5) buffer.write('.');
      if (index == 8) buffer.write('/');
      if (index == 12) buffer.write('-');
      buffer.write(value[index]);
    }
    return buffer.toString();
  }
}

class TaxDocumentInputFormatter extends TextInputFormatter {
  const TaxDocumentInputFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final digits = TaxDocumentUtils.digits(newValue.text);
    final limited = digits.length > 14 ? digits.substring(0, 14) : digits;
    final formatted = TaxDocumentUtils.format(limited);
    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
  }
}
