import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/device_settings.dart';

/// Ajustes → "Este equipo" (Android): what only concerns this device.
class DeviceView extends ConsumerWidget {
  const DeviceView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(keepScreenOnProvider).value;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        SwitchListTile(
          key: const Key('keep-screen-on'),
          title: const Text('Mantener pantalla encendida'),
          subtitle: const Text(
            'Con la app abierta, la pantalla no se apaga sola y los cambios '
            'de la PC llegan sin tocar la tablet. Al bloquearla o salir de la '
            'app se apaga como siempre.',
          ),
          value: on ?? true,
          onChanged: on == null
              ? null
              : (v) => ref.read(keepScreenOnProvider.notifier).set(on: v),
        ),
      ],
    );
  }
}
