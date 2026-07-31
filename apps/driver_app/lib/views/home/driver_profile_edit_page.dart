import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/theme/app_theme.dart';
import '../../services/driver_service.dart';
import '../../services/profile_service.dart';
import '../../widgets/app_skeleton.dart';

class DriverProfileEditPage extends StatefulWidget {
  const DriverProfileEditPage({super.key});

  @override
  State<DriverProfileEditPage> createState() =>
      _DriverProfileEditPageState();
}

class _DriverProfileEditPageState extends State<DriverProfileEditPage> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _document = TextEditingController();
  final _driverService = DriverService();
  final _profileService = ProfileService();
  DateTime? _birthDate;
  bool _loading = true;
  bool _saving = false;
  bool _documentLocked = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _document.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final profile = await _profileService.getCurrentProfile();
      final driver = await _driverService.ensureCurrentDriver();
      final profileDocument = _digits(profile?.taxDocument);
      final driverDocument = _digits(driver['document_number']);
      final document = profileDocument.isNotEmpty
          ? profileDocument
          : driverDocument;

      _name.text = profile?.name ?? '';
      _phone.text = profile?.phone ?? '';
      _document.text = _formatTaxDocument(document);
      _documentLocked = profileDocument.isNotEmpty;
      _birthDate = DateTime.tryParse('${driver['birth_date'] ?? ''}');
    } catch (e) {
      _error = _message(e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Dados pessoais')),
      body: _loading
          ? const AppSettingsSkeleton(
              padding: EdgeInsets.fromLTRB(24, 16, 24, 42),
            )
          : Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(24, 16, 24, 42),
                children: [
                  Text(
                    'Seu perfil',
                    style: Theme.of(context).textTheme.displaySmall,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Esses dados também são usados para gerar Pix e boleto na carteira digital.',
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                  const SizedBox(height: 26),
                  TextFormField(
                    controller: _name,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(labelText: 'Nome completo'),
                    validator: _required,
                  ),
                  const SizedBox(height: 14),
                  TextFormField(
                    controller: _phone,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(labelText: 'Telefone'),
                    validator: _required,
                  ),
                  const SizedBox(height: 14),
                  TextFormField(
                    controller: _document,
                    readOnly: _documentLocked,
                    keyboardType: TextInputType.number,
                    inputFormatters: const [_CpfCnpjInputFormatter()],
                    decoration: InputDecoration(
                      labelText: 'CPF ou CNPJ',
                      hintText: '000.000.000-00',
                      helperText: _documentLocked
                          ? 'Documento validado e protegido.'
                          : 'Usado para cobranças Pix e boleto.',
                      suffixIcon: _documentLocked
                          ? const Icon(Icons.lock_outline_rounded)
                          : null,
                    ),
                    validator: _validateTaxDocument,
                  ),
                  const SizedBox(height: 14),
                  InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: _pickBirthDate,
                    child: InputDecorator(
                      decoration: const InputDecoration(
                        labelText: 'Data de nascimento',
                        suffixIcon: Icon(Icons.calendar_month_outlined),
                      ),
                      child: Text(
                        _birthDate == null
                            ? 'Selecionar data'
                            : '${_birthDate!.day.toString().padLeft(2, '0')}/${_birthDate!.month.toString().padLeft(2, '0')}/${_birthDate!.year}',
                      ),
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppTheme.isDark(context)
                            ? const Color(0xFF2B1718)
                            : const Color(0xFFFFEEEE),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Text(_error!),
                    ),
                  ],
                  const SizedBox(height: 26),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(56),
                      shape: const StadiumBorder(),
                    ),
                    onPressed: _saving ? null : _save,
                    icon: _saving
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.save_outlined),
                    label: Text(_saving ? 'Salvando…' : 'Salvar alterações'),
                  ),
                ],
              ),
            ),
    );
  }

  Future<void> _pickBirthDate() async {
    final now = DateTime.now();
    final value = await showDatePicker(
      context: context,
      initialDate: _birthDate ?? DateTime(now.year - 25),
      firstDate: DateTime(1940),
      lastDate: DateTime(now.year - 18, now.month, now.day),
    );
    if (value != null) setState(() => _birthDate = value);
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await _driverService.updatePersonalData(
        name: _name.text,
        phone: _phone.text,
        documentNumber: _document.text,
        birthDate: _birthDate,
      );
      if (!mounted) return;
      setState(() => _documentLocked = true);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Dados atualizados e CPF/CNPJ sincronizado.')),
      );
      Navigator.of(context).pop();
    } catch (e) {
      if (mounted) setState(() => _error = _message(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String? _required(String? value) =>
      value == null || value.trim().isEmpty ? 'Campo obrigatório' : null;

  String? _validateTaxDocument(String? value) {
    final document = _digits(value);
    if (document.length == 11 && _isValidCpf(document)) return null;
    if (document.length == 14 && _isValidCnpj(document)) return null;
    return 'Informe um CPF ou CNPJ válido';
  }

  static String _message(Object error) {
    return error.toString().replaceFirst(RegExp(r'^Exception:\s*'), '').trim();
  }
}

class _CpfCnpjInputFormatter extends TextInputFormatter {
  const _CpfCnpjInputFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final digits = _digits(newValue.text);
    final limited = digits.length > 14 ? digits.substring(0, 14) : digits;
    final formatted = _formatTaxDocument(limited);
    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
  }
}

String _digits(Object? value) =>
    value?.toString().replaceAll(RegExp(r'[^0-9]'), '') ?? '';

String _formatTaxDocument(String value) {
  final digits = _digits(value);
  if (digits.length <= 11) {
    final buffer = StringBuffer();
    for (var index = 0; index < digits.length; index++) {
      if (index == 3 || index == 6) buffer.write('.');
      if (index == 9) buffer.write('-');
      buffer.write(digits[index]);
    }
    return buffer.toString();
  }

  final limited = digits.length > 14 ? digits.substring(0, 14) : digits;
  final buffer = StringBuffer();
  for (var index = 0; index < limited.length; index++) {
    if (index == 2 || index == 5) buffer.write('.');
    if (index == 8) buffer.write('/');
    if (index == 12) buffer.write('-');
    buffer.write(limited[index]);
  }
  return buffer.toString();
}

bool _isValidCpf(String value) {
  final cpf = _digits(value);
  if (cpf.length != 11 || RegExp(r'^(\d)\1{10}$').hasMatch(cpf)) {
    return false;
  }
  var sum = 0;
  for (var index = 0; index < 9; index++) {
    sum += int.parse(cpf[index]) * (10 - index);
  }
  var digit = (sum * 10) % 11;
  if (digit == 10) digit = 0;
  if (digit != int.parse(cpf[9])) return false;

  sum = 0;
  for (var index = 0; index < 10; index++) {
    sum += int.parse(cpf[index]) * (11 - index);
  }
  digit = (sum * 10) % 11;
  if (digit == 10) digit = 0;
  return digit == int.parse(cpf[10]);
}

bool _isValidCnpj(String value) {
  final cnpj = _digits(value);
  if (cnpj.length != 14 || RegExp(r'^(\d)\1{13}$').hasMatch(cnpj)) {
    return false;
  }
  const firstWeights = [5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2];
  const secondWeights = [6, 5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2];

  int calculate(List<int> weights, int length) {
    var sum = 0;
    for (var index = 0; index < length; index++) {
      sum += int.parse(cnpj[index]) * weights[index];
    }
    final remainder = sum % 11;
    return remainder < 2 ? 0 : 11 - remainder;
  }

  if (calculate(firstWeights, 12) != int.parse(cnpj[12])) return false;
  return calculate(secondWeights, 13) == int.parse(cnpj[13]);
}
