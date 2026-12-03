import 'package:flutter/material.dart';
import 'package:utilityhub/core/widgets/crypto_responsive_content.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:utilityhub/features/crypto/data/crypto_api_service.dart';

class CryptoCustomerOnboardingScreen extends StatefulWidget {
  const CryptoCustomerOnboardingScreen({super.key});
  @override
  State<CryptoCustomerOnboardingScreen> createState() =>
      _CryptoCustomerOnboardingScreenState();
}

class _CryptoCustomerOnboardingScreenState
    extends State<CryptoCustomerOnboardingScreen> {
  final _form = GlobalKey<FormState>();
  late final Map<String, TextEditingController> _c;
  bool _accepted = false, _saving = false;
  String? _error;
  @override
  void initState() {
    super.initState();
    final user = FirebaseAuth.instance.currentUser;
    final display = (user?.displayName ?? '').trim().split(RegExp(r'\s+'));
    _c = {
      'first_name': TextEditingController(
        text: display.isNotEmpty ? display.first : '',
      ),
      'last_name': TextEditingController(
        text: display.length > 1 ? display.skip(1).join(' ') : '',
      ),
      'email': TextEditingController(text: user?.email ?? ''),
      'phone': TextEditingController(text: user?.phoneNumber ?? ''),
      'birth_date': TextEditingController(),
      'street': TextEditingController(),
      'city': TextEditingController(),
      'state': TextEditingController(),
      'postal_code': TextEditingController(),
      'country': TextEditingController(text: 'NG'),
    };
  }

  @override
  void dispose() {
    for (final c in _c.values) c.dispose();
    super.dispose();
  }

  String? _required(String? v) =>
      (v == null || v.trim().isEmpty) ? 'Required' : null;
  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    if (!_accepted) {
      setState(
        () => _error = 'Please accept the Busha customer terms to continue.',
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final body = {
      'email': _c['email']!.text.trim(),
      'phone': _c['phone']!.text.trim(),
      'birth_date': _c['birth_date']!.text.trim(),
      'first_name': _c['first_name']!.text.trim(),
      'last_name': _c['last_name']!.text.trim(),
      'has_accepted_terms': true,
      'country_id': 'NG',
      'address': {
        'street': _c['street']!.text.trim(),
        'city': _c['city']!.text.trim(),
        'state': _c['state']!.text.trim(),
        'postal_code': _c['postal_code']!.text.trim(),
        'country': _c['country']!.text.trim().toUpperCase(),
      },
    };
    try {
      await CryptoApiService.createMyCustomerProfile(body);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted)
        setState(() {
          _saving = false;
          _error = e.toString().replaceFirst('Exception: ', '');
        });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFF0D1117),
    appBar: AppBar(
      backgroundColor: const Color(0xFF111820),
      title: const Text('Crypto customer profile'),
    ),
    body: CryptoResponsiveContent(padding: EdgeInsets.zero, child: Form(
      key: _form,
      child: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFF14232D),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Text(
              'Busha requires an individual customer profile before crypto trading. Use your accurate legal details. If a profile request becomes uncertain, it may require support review before you retry.',
              style: TextStyle(color: Colors.white70, height: 1.4),
            ),
          ),
          const SizedBox(height: 18),
          _field('First name', 'first_name'),
          _field('Last name', 'last_name'),
          _field('Email', 'email', keyboard: TextInputType.emailAddress),
          _field('Phone number', 'phone', keyboard: TextInputType.phone),
          _field(
            'Date of birth (YYYY-MM-DD)',
            'birth_date',
            hint: '1995-04-21',
          ),
          const SizedBox(height: 8),
          _field('Street address', 'street'),
          _field('City', 'city'),
          _field('State', 'state'),
          _field('Postal code', 'postal_code'),
          _field('Country code (2 letters)', 'country', hint: 'NG'),
          const SizedBox(height: 8),
          CheckboxListTile(
            value: _accepted,
            onChanged: _saving
                ? null
                : (v) => setState(() => _accepted = v == true),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text(
              'I accept the Busha customer terms and confirm my details are accurate.',
              style: TextStyle(color: Colors.white70, fontSize: 13),
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                _error!,
                style: const TextStyle(color: Colors.redAccent),
              ),
            ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _saving ? null : _submit,
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF20C997),
              foregroundColor: Colors.black,
              padding: const EdgeInsets.symmetric(vertical: 15),
            ),
            child: _saving
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text(
                    'Create crypto customer profile',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
          ),
          const SizedBox(height: 12),
          const Text(
            'Profile creation is a one-time provider operation. If it fails after submission, the backend may mark it for review; contact support rather than repeatedly submitting.',
            style: TextStyle(color: Colors.white54, fontSize: 12, height: 1.4),
          ),
        ],
      ),
    )),
  );
  Widget _field(
    String label,
    String key, {
    TextInputType? keyboard,
    String? hint,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      controller: _c[key],
      enabled: !_saving,
      keyboardType: keyboard,
      validator: _required,
      style: const TextStyle(color: Colors.white),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        labelStyle: const TextStyle(color: Colors.white60),
        hintStyle: const TextStyle(color: Colors.white30),
        filled: true,
        fillColor: const Color(0xFF19232E),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Colors.white12),
        ),
      ),
    ),
  );
}
