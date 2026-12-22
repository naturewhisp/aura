// Strumento usa e getta per provare sul telefono l'installazione di un aggiornamento:
// flutter build apk --debug --target-platform android-arm64 -t tool/update_probe.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const _version = String.fromEnvironment('AURA_APP_VERSION');
const _update = MethodChannel('aura/update');
const _llm = MethodChannel('aura/llm');

void main() => runApp(const MaterialApp(home: _Probe()));

class _Probe extends StatefulWidget {
  const _Probe();

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  Timer? _timer;
  String _canInstall = '?';
  String _status = '?';
  String _message = '';

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _refresh());
    _refresh();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      final canInstall = await _update.invokeMethod<bool>('canInstall');
      final package = await _package();
      final status = await _update.invokeMapMethod<String, Object?>(
        'status',
        package,
      );
      if (!mounted) return;
      setState(() {
        _canInstall = '$canInstall';
        _status = '${status?['phase']} / ${status?['error']} / '
            '${package['fileName']}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = 'non leggibile (${e.runtimeType})');
    }
  }

  /// La versione installata va informata di quella successiva: il file
  /// `updates/probe.json` prevale sui valori fissati in compilazione.
  Future<Map<String, Object?>> _package() async {
    final dir = await _llm.invokeMethod<String>('dataDir');
    final file = File('$dir/updates/probe.json');
    if (file.existsSync()) {
      return jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    }
    return const {
      'fileName': String.fromEnvironment('PROBE_FILE'),
      'sizeBytes': int.fromEnvironment('PROBE_SIZE'),
      'sha256': String.fromEnvironment('PROBE_SHA'),
    };
  }

  Future<void> _install() async {
    try {
      final package = await _package();
      await _update.invokeMethod<void>('install', package);
      _message = 'Richiesta: ${package['fileName']}';
    } catch (e) {
      _message = 'Richiesta non riuscita (${e.runtimeType}).';
    }
    await _refresh();
  }

  Widget _button(String label, VoidCallback onPressed) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(72)),
          onPressed: onPressed,
          child: Text(label),
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _button(
                'Permesso',
                () => _update.invokeMethod<void>('requestPermission'),
              ),
              _button('Installa', _install),
              _button('Aggiorna stato', _refresh),
              const Text('Versione: $_version'),
              Text('Può installare: $_canInstall'),
              Text('Stato: $_status'),
              Text(_message),
            ],
          ),
        ),
      );
}
