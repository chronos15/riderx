import 'package:flutter/material.dart';

class DriverController extends ChangeNotifier {
  bool online = false;

  void setOnline(bool value) {
    online = value;
    notifyListeners();
  }
}
