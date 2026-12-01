import 'package:flutter/material.dart';

void main() {
  runApp(const SenpaperaApp());
}

class SenpaperaApp extends StatelessWidget {
  const SenpaperaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Senpapera',
      theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo)),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Senpapera')),
      body: const Center(child: Text('Your new app starts here.')),
    );
  }
}
