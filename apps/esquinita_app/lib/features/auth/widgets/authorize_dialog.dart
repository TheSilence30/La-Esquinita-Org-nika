import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme.dart';
import '../application/auth_providers.dart';

/// "Autoriza un Administrador": someone with [permission] types their PIN
/// on this device, for a task outside the role of the user on screen
/// (docs/modelo-datos.md §4). The PIN is checked here and never sent.
/// Returns the id of who authorized, or null when cancelled.
Future<String?> askAuthorization(
  BuildContext context, {
  required String permission,
  required String what,
}) => showDialog<String>(
  context: context,
  builder: (_) => _AuthorizeDialog(permission: permission, what: what),
);

class _AuthorizeDialog extends ConsumerStatefulWidget {
  const _AuthorizeDialog({required this.permission, required this.what});

  final String permission;

  /// What is authorized ("Sacar 2 und de stock").
  final String what;

  @override
  ConsumerState<_AuthorizeDialog> createState() => _AuthorizeDialogState();
}

class _AuthorizeDialogState extends ConsumerState<_AuthorizeDialog> {
  late final _who = ref.read(localAuthProvider).authorizers(widget.permission);
  final _pin = TextEditingController();
  String? _user;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    final user = _user;
    if (user == null || _pin.text.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final why = await ref
        .read(localAuthProvider)
        .authorizeWithPin(user, _pin.text, widget.permission);
    if (!mounted) return;
    if (why == null) return Navigator.pop(context, user);
    setState(() {
      _busy = false;
      _error = why;
      _pin.clear();
    });
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _who,
    builder: (context, snap) {
      final who = snap.data;
      if (who != null && who.length == 1) _user ??= who.single.id;
      return AlertDialog(
        title: const Text('Autoriza un Administrador'),
        content: SizedBox(
          width: 360,
          child: who == null
              ? const SizedBox(
                  height: 80,
                  child: Center(child: CircularProgressIndicator()),
                )
              : who.isEmpty
              ? const Text(
                  'Ningún Administrador puede autorizar en este equipo. Debe '
                  'entrar aquí una vez con su contraseña.',
                  key: Key('no-authorizers'),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(widget.what),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: _user,
                      decoration: const InputDecoration(
                        labelText: 'Administrador',
                        border: OutlineInputBorder(),
                      ),
                      items: [
                        for (final a in who)
                          DropdownMenuItem(
                            value: a.id,
                            child: Text(a.fullName),
                          ),
                      ],
                      onChanged: (v) => setState(() => _user = v),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      key: const Key('authorize-pin'),
                      controller: _pin,
                      obscureText: true,
                      autofocus: true,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(6),
                      ],
                      decoration: const InputDecoration(
                        labelText: 'PIN',
                        border: OutlineInputBorder(),
                      ),
                      onSubmitted: (_) => _check(),
                    ),
                    if (_error case final e?)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          e,
                          key: const Key('authorize-error'),
                          style: const TextStyle(color: EsquinitaColors.red),
                        ),
                      ),
                  ],
                ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          if (who?.isNotEmpty ?? false)
            FilledButton(
              key: const Key('authorize-ok'),
              onPressed: _busy ? null : _check,
              child: const Text('Autorizar'),
            ),
        ],
      );
    },
  );
}
