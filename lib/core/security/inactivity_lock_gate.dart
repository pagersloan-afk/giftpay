import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:utilityhub/config/api.dart';

/// Locks the authenticated app after one minute without interaction.
/// Unlock is verified by the backend against the user's existing transaction PIN.
class InactivityLockGate extends StatefulWidget {
  const InactivityLockGate({super.key, required this.child});
  final Widget child;

  @override
  State<InactivityLockGate> createState() => _InactivityLockGateState();
}

class _InactivityLockGateState extends State<InactivityLockGate>
    with WidgetsBindingObserver {
  static const _idleDuration = Duration(minutes: 1);
  Timer? _idleTimer;
  DateTime? _backgroundedAt;
  bool _locked = false;
  bool _checking = false;
  String? _message;
  final _pin = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _armTimer();
  }

  @override
  void dispose() {
    _idleTimer?.cancel();
    _pin.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  bool get _authenticated => FirebaseAuth.instance.currentUser != null;

  void _armTimer() {
    _idleTimer?.cancel();
    if (!_authenticated || _locked) return;
    _idleTimer = Timer(_idleDuration, () {
      if (mounted && _authenticated) setState(() => _locked = true);
    });
  }

  void _activity() {
    if (!_locked) _armTimer();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _backgroundedAt ??= DateTime.now();
      _idleTimer?.cancel();
    } else if (state == AppLifecycleState.resumed) {
      final away = _backgroundedAt == null
          ? Duration.zero
          : DateTime.now().difference(_backgroundedAt!);
      _backgroundedAt = null;
      if (_authenticated && away >= _idleDuration) {
        setState(() => _locked = true);
      } else {
        _armTimer();
      }
    }
  }

  Future<void> _unlock() async {
    if (_checking) return;
    final pin = _pin.text.trim();
    if (!RegExp(r'^\d{4}$').hasMatch(pin)) {
      setState(() => _message = 'Enter your 4-digit transaction PIN.');
      return;
    }
    setState(() {
      _checking = true;
      _message = null;
    });
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) throw Exception('Your session has expired. Sign in again.');
      final token = await user.getIdToken();
      final response = await http.post(
        Uri.parse(ApiConfig.apiRoute('/transaction-pin/verify')),
        headers: {
          'Authorization': 'Bearer $token',
          'Accept': 'application/json',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({'transactionPin': pin}),
      );
      Map<String, dynamic> data;
      try {
        data = Map<String, dynamic>.from(jsonDecode(response.body) as Map);
      } catch (_) {
        throw Exception('Unable to verify your PIN right now.');
      }
      if (response.statusCode >= 200 && response.statusCode < 300 && data['status'] == true) {
        _pin.clear();
        if (mounted) setState(() => _locked = false);
        _armTimer();
      } else {
        final code = (data['code'] ?? '').toString();
        final msg = (data['message'] ?? 'Incorrect transaction PIN.').toString();
        _pin.clear();
        setState(() => _message = code == 'PIN_LOCKED'
            ? 'PIN verification is temporarily locked. Try again later.'
            : msg);
      }
    } catch (e) {
      _pin.clear();
      setState(() => _message = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_authenticated) return widget.child;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _activity(),
      onPointerMove: (_) => _activity(),
      onPointerSignal: (_) => _activity(),
      child: Stack(
        children: [
          widget.child,
          if (_locked)
            Positioned.fill(
              child: Material(
                color: const Color(0xFF0D1117),
                child: SafeArea(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 380),
                      child: Padding(
                        padding: const EdgeInsets.all(28),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.lock_rounded, size: 54, color: Color(0xFF20C997)),
                            const SizedBox(height: 18),
                            const Text('GiftPay is locked', style: TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800)),
                            const SizedBox(height: 8),
                            const Text('Enter your transaction PIN to continue.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white70)),
                            const SizedBox(height: 24),
                            TextField(
                              controller: _pin,
                              autofocus: true,
                              obscureText: true,
                              keyboardType: TextInputType.number,
                              textAlign: TextAlign.center,
                              maxLength: 4,
                              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(4)],
                              style: const TextStyle(color: Colors.white, letterSpacing: 14, fontSize: 24),
                              decoration: InputDecoration(
                                counterText: '',
                                hintText: '••••',
                                hintStyle: const TextStyle(color: Colors.white30, letterSpacing: 12),
                                filled: true,
                                fillColor: const Color(0xFF19232E),
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                              ),
                              onChanged: (value) {
                                // Verify immediately after the fourth digit.
                                // _unlock() sets _checking synchronously, so the
                                // retained button cannot trigger a duplicate request.
                                if (value.length == 4 && !_checking) {
                                  _unlock();
                                }
                              },
                              onSubmitted: (_) => _unlock(),
                            ),
                            if (_message != null) ...[
                              const SizedBox(height: 8),
                              Text(_message!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.orangeAccent)),
                            ],
                            const SizedBox(height: 18),
                            SizedBox(
                              width: double.infinity,
                              child: FilledButton(
                                onPressed: _checking ? null : _unlock,
                                style: FilledButton.styleFrom(backgroundColor: const Color(0xFF20C997), foregroundColor: Colors.black, padding: const EdgeInsets.symmetric(vertical: 15)),
                                child: _checking ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Unlock GiftPay'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
