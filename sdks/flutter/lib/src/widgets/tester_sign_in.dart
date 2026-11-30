import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../controller.dart';
import '../models.dart';
import '../strings.dart';

/// Sign in as tester (test environments only): an e-mail code ties reports to the person, whatever
/// test account the app uses, so the team's rules for their group apply.
class TesterSignInView extends StatefulWidget {
  /// Creates the sign-in view.
  const TesterSignInView({super.key, required this.controller, required this.strings, required this.onDone});

  /// The SDK controller that holds the session.
  final SeaproofController controller;

  /// Texts.
  final SeaproofStrings strings;

  /// Called with the tester after signing in, or null when the person cancels.
  final ValueChanged<SeaproofTester?> onDone;

  @override
  State<TesterSignInView> createState() => _TesterSignInViewState();
}

class _TesterSignInViewState extends State<TesterSignInView> {
  final TextEditingController _email = TextEditingController();
  final TextEditingController _code = TextEditingController();
  bool _sent = false;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _email.addListener(_changed);
    _code.addListener(_changed);
  }

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    super.dispose();
  }

  void _changed() => setState(() {});

  bool get _canSubmit => !_busy && (_sent ? _code.text.trim().length == 6 : _email.text.trim().contains('@'));

  Future<void> _submit() async {
    if (!_canSubmit) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (!_sent) {
        await widget.controller.requestTesterCode(_email.text);
        if (mounted) {
          setState(() => _sent = true);
        }
      } else {
        final tester = await widget.controller.signInTester(_email.text, _code.text);
        widget.onDone(tester);
      }
    } on SeaproofException catch (e) {
      debugPrint('Seaproof: tester sign-in failed ($e).');
      if (mounted) {
        setState(() => _error = _sent ? widget.strings.testerCodeFailed : widget.strings.failed);
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = widget.strings;
    final theme = Theme.of(context);
    return ListView(
      key: const ValueKey('seaproof-tester-sign-in'),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      children: [
        Text(strings.testerNote, style: theme.textTheme.bodyMedium),
        const SizedBox(height: 16),
        TextField(
          key: const ValueKey('seaproof-tester-email'),
          controller: _email,
          enabled: !_sent && !_busy,
          keyboardType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.email],
          textInputAction: TextInputAction.send,
          onSubmitted: (_) => unawaited(_submit()),
          decoration: InputDecoration(labelText: strings.testerEmail, border: const OutlineInputBorder()),
        ),
        if (_sent) ...[
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Text(
              strings.testerCodeSent.replaceAll('{email}', _email.text.trim()),
              style: theme.textTheme.bodySmall,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('seaproof-tester-code'),
            controller: _code,
            enabled: !_busy,
            autofocus: true,
            keyboardType: TextInputType.number,
            autofillHints: const [AutofillHints.oneTimeCode],
            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => unawaited(_submit()),
            decoration: InputDecoration(labelText: strings.testerCode, border: const OutlineInputBorder()),
          ),
        ],
        if (_error case final error?) ...[
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Text(error, style: TextStyle(color: theme.colorScheme.error)),
          ),
        ],
        const SizedBox(height: 16),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 8,
          children: [
            TextButton(
              key: const ValueKey('seaproof-tester-back'),
              onPressed: _busy
                  ? null
                  : () {
                      if (_sent) {
                        setState(() {
                          _sent = false;
                          _code.clear();
                          _error = null;
                        });
                      } else {
                        widget.onDone(null);
                      }
                    },
              child: Text(_sent ? strings.testerOtherAddress : strings.cancel),
            ),
            FilledButton(
              key: const ValueKey('seaproof-tester-submit'),
              onPressed: _canSubmit ? () => unawaited(_submit()) : null,
              child: Text(_sent ? strings.testerSignInButton : strings.testerSendCode),
            ),
          ],
        ),
      ],
    );
  }
}
