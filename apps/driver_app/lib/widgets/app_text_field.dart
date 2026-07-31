import 'package:flutter/material.dart';

class AppTextField extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final String? hint;
  final IconData? icon;
  final IconData? suffixIcon;
  final bool obscureText;
  final TextInputType? keyboardType;
  final VoidCallback? onSuffixTap;

  const AppTextField({
    super.key,
    required this.controller,
    required this.label,
    this.hint,
    this.icon,
    this.suffixIcon,
    this.obscureText = false,
    this.keyboardType,
    this.onSuffixTap,
  });

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      obscureText: obscureText,
      keyboardType: keyboardType,
      cursorWidth: 1.2,
      style: const TextStyle(fontWeight: FontWeight.w300, fontSize: 14.5, letterSpacing: -.05),
      decoration: InputDecoration(
        prefixIcon: icon == null ? null : Icon(icon, size: 20),
        suffixIcon: suffixIcon == null ? null : IconButton(icon: Icon(suffixIcon, size: 20), onPressed: onSuffixTap),
        labelText: label,
        hintText: hint,
      ),
    );
  }
}
