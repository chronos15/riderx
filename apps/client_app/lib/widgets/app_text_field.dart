import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class AppTextField extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final String? hint;
  final IconData? icon;
  final IconData? suffixIcon;
  final bool obscureText;
  final bool readOnly;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final List<TextInputFormatter>? inputFormatters;
  final String? errorText;
  final VoidCallback? onSuffixTap;
  final VoidCallback? onTap;

  const AppTextField({
    super.key,
    required this.controller,
    required this.label,
    this.hint,
    this.icon,
    this.suffixIcon,
    this.obscureText = false,
    this.readOnly = false,
    this.keyboardType,
    this.textInputAction,
    this.inputFormatters,
    this.errorText,
    this.onSuffixTap,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      obscureText: obscureText,
      readOnly: readOnly,
      keyboardType: keyboardType,
      textInputAction: textInputAction,
      inputFormatters: inputFormatters,
      onTap: onTap,
      cursorWidth: 1.2,
      style: const TextStyle(
        fontWeight: FontWeight.w300,
        fontSize: 14.5,
        letterSpacing: -.05,
      ),
      decoration: InputDecoration(
        prefixIcon: icon == null ? null : Icon(icon, size: 20),
        suffixIcon: suffixIcon == null
            ? null
            : IconButton(
                icon: Icon(suffixIcon, size: 20),
                onPressed: onSuffixTap,
              ),
        labelText: label,
        hintText: hint,
        errorText: errorText,
      ),
    );
  }
}
