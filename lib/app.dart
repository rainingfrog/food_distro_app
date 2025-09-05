import 'package:flutter/material.dart';
import 'pages/splash_page.dart';

class FamilyInventoryApp extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Family Inventory',
      theme: ThemeData(primarySwatch: Colors.teal),
      home: SplashPage(),
    );
  }
}
