import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:utilityhub/config/api.dart';
import 'package:utilityhub/core/theme/giftpay_theme.dart';
import 'package:utilityhub/core/widgets/app_responsive_layout.dart';

import 'verify_meter_screen.dart';

class ElectricityScreen extends StatefulWidget {
  const ElectricityScreen({super.key});

  @override
  State<ElectricityScreen> createState() => _ElectricityScreenState();
}

class _ElectricityScreenState extends State<ElectricityScreen> {
  bool loading = true;
  String? errorMessage;
  List<Map<String, dynamic>> discos = [];
  String? selectedDiscoCode;

  @override
  void initState() {
    super.initState();
    fetchDiscos();
  }

  Future<void> fetchDiscos() async {
    if (!mounted) return;
    setState(() {
      loading = true;
      errorMessage = null;
    });

    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) {
        throw Exception('Your session has expired. Please sign in again.');
      }

      final token = await user.getIdToken();
      if (token == null || token.isEmpty) {
        throw Exception('Unable to authenticate your session. Please sign in again.');
      }

      // The backend serves its configured Disco list locally. This request
      // needs Firebase authentication, but does not depend on ClubKonnect
      // being online.
      final response = await http.get(
        Uri.parse(ApiConfig.api('/api/electricity/discos')),
        headers: {
          'Authorization': 'Bearer $token',
          'Accept': 'application/json',
        },
      ).timeout(const Duration(seconds: 20));

      debugPrint('DISCO HTTP STATUS: ${response.statusCode}');
      debugPrint('DISCO RESPONSE: ${response.body}');

      Map<String, dynamic> decoded;
      try {
        decoded = Map<String, dynamic>.from(jsonDecode(response.body) as Map);
      } catch (_) {
        throw Exception('The electricity service returned an invalid response. Please try again.');
      }

      if (response.statusCode == 401 || response.statusCode == 403) {
        throw Exception('Your session has expired. Please sign in again.');
      }
      if (response.statusCode != 200 || decoded['status'] != true) {
        throw Exception(
          (decoded['message'] ?? 'Unable to load electricity providers. Please try again.')
              .toString(),
        );
      }

      final rawItems = decoded['data'];
      if (rawItems is! List) {
        throw Exception('The electricity provider list is temporarily unavailable.');
      }

      final loaded = rawItems
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .where((item) =>
              item['code'] != null &&
              item['name'] != null &&
              item['code'].toString().trim().isNotEmpty &&
              item['name'].toString().trim().isNotEmpty)
          .toList();

      if (loaded.isEmpty) {
        throw Exception('No electricity providers are available right now. Please try again shortly.');
      }

      if (!mounted) return;
      setState(() {
        discos = loaded;
        final stillExists = loaded.any(
          (item) => item['code'].toString() == selectedDiscoCode,
        );
        if (!stillExists) selectedDiscoCode = null;
        loading = false;
        errorMessage = null;
      });
    } catch (error) {
      debugPrint('FETCH DISCOS ERROR: $error');
      if (!mounted) return;
      setState(() {
        discos = [];
        loading = false;
        errorMessage = error.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  void _startPurchase() {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please sign in to continue.')),
      );
      return;
    }
    if (selectedDiscoCode == null) return;

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => VerifyMeterScreen(
          discoCode: selectedDiscoCode!,
          userId: user.uid,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: const AppHeaderr(title: 'Buy Electricity'),
      body: AppResponsiveLayout(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: loading
              ? const Center(child: CircularProgressIndicator())
              : errorMessage != null
                  ? Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 420),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 76,
                              height: 76,
                              decoration: BoxDecoration(
                                color: theme.colorScheme.error.withOpacity(0.10),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                Icons.electrical_services_outlined,
                                size: 38,
                                color: theme.colorScheme.error,
                              ),
                            ),
                            const SizedBox(height: 18),
                            Text(
                              'Electricity providers unavailable',
                              textAlign: TextAlign.center,
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              errorMessage!,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.onSurface.withOpacity(0.70),
                              ),
                            ),
                            const SizedBox(height: 22),
                            SizedBox(
                              width: double.infinity,
                              child: ElevatedButton.icon(
                                onPressed: fetchDiscos,
                                icon: const Icon(Icons.refresh),
                                label: const Text('Try again'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Choose your electricity provider',
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Select the distribution company connected to your meter.',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurface.withOpacity(0.65),
                          ),
                        ),
                        const SizedBox(height: 24),
                        DropdownButtonFormField<String>(
                          value: selectedDiscoCode,
                          isExpanded: true,
                          dropdownColor: const Color(0xFF101827),
                          decoration: InputDecoration(
                            labelText: 'Electricity provider',
                            prefixIcon: const Icon(Icons.electrical_services_outlined),
                            filled: true,
                            fillColor: theme.colorScheme.surface,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(16),
                              borderSide: BorderSide(
                                color: theme.colorScheme.outline.withOpacity(0.35),
                              ),
                            ),
                          ),
                          items: discos.map((disco) {
                            final code = disco['code'].toString();
                            final name = disco['name'].toString();
                            return DropdownMenuItem<String>(
                              value: code,
                              child: Row(
                                children: [
                                  Container(
                                    width: 34,
                                    height: 34,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Text(
                                      _initials(name),
                                      style: const TextStyle(
                                        color: Color(0xFF172033),
                                        fontSize: 10,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      name,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(color: Colors.white),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }).toList(),
                          onChanged: (value) => setState(() => selectedDiscoCode = value),
                        ),
                        const SizedBox(height: 24),
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton(
                            onPressed: selectedDiscoCode == null ? null : _startPurchase,
                            style: ElevatedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 17),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            child: const Text('Continue'),
                          ),
                        ),
                      ],
                    ),
        ),
      ),
    );
  }

  String _initials(String name) {
    final words = name.trim().split(RegExp(r'\s+')).where((word) => word.isNotEmpty).toList();
    if (words.isEmpty) return 'EP';
    if (words.length == 1) {
      final word = words.first;
      return word.substring(0, word.length > 1 ? 2 : 1).toUpperCase();
    }
    return '${words.first[0]}${words[1][0]}'.toUpperCase();
  }
}
