import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_paystack_plus/flutter_paystack_plus.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

// Web-only import (safe)
import 'package:universal_html/html.dart' as html;
import 'package:utilityhub/config/api.dart';
import 'package:utilityhub/features/wallet/transfer/wigets/pin_entry_dialog.dart';

import 'package:utilityhub/core/widgets/app_responsive_layout.dart';
import 'data_processing_screen.dart';
import 'success_dialog.dart';

// SECTIONS
import 'sections/data_network_section.dart';
import 'sections/data_category_section.dart';
import 'sections/data_plan_grid_section.dart';
import 'sections/data_payment_section.dart';

class DataScreen extends StatefulWidget {
  const DataScreen({super.key});

  @override
  State<DataScreen> createState() => _DataScreenState();
}

class _DataScreenState extends State<DataScreen> {
  static const String _smileNetworkCode = '__giftpay_smile_data__';

  final phoneCtrl = TextEditingController();

  // This is now a Monnify biller code, not a hard-coded
  // ClubKonnect-style network code.
  String selectedNetworkCode = "";

  String? selectedPlanId;

  bool loading = false;
  bool loadingNetworks = false;
  bool loadingPlans = false;
  bool payWithWallet = true;

  List<dynamic> plans = [];
  List<dynamic> filteredPlans = [];

  // Monnify DATA billers returned by the backend.
  // key   = Monnify biller code
  // value = Monnify biller name
  Map<String, String> networkNames = {};

  String activeCategory = "All";

  final List<String> categories = [
    "All",
    "Daily",
    "Weekly",
    "Monthly",
    "SME",
    "Awoof",
    "Direct",
  ];

  String get baseUrl => ApiConfig.baseUrl;

  // ============================================================
  // PRESENTATION ONLY
  //
  // These mappings do NOT decide which networks are available.
  // Monnify decides availability. These are only used to retain
  // the existing network-specific visual theme for known names.
  // ============================================================

  Color _themeColorForNetwork(String name) {
    final normalized = name.toLowerCase();

    if (normalized.contains("mtn")) {
      return const Color(0xFFFFCC00);
    }

    if (normalized.contains("glo")) {
      return const Color(0xFF00A859);
    }

    if (normalized.contains("airtel")) {
      return const Color(0xFFE60000);
    }

    if (normalized.contains("9mobile") ||
        normalized.contains("9 mobile") ||
        normalized.contains("etisalat")) {
      return const Color(0xFF006E3A);
    }

    // Generic fallback for a new Monnify biller.
    return Colors.blue;
  }

  String _networkNameForSelectedCode() {
    return networkNames[selectedNetworkCode] ?? "";
  }

  Color get themeColor => _themeColorForNetwork(_networkNameForSelectedCode());

  // ============================================================
  // MONNIFY DATA BILLER DISCOVERY
  // ============================================================
  Future<void> fetchNetworks() async {
    if (!mounted) {
      return;
    }

    setState(() {
      loadingNetworks = true;
      loadingPlans = false;
      selectedNetworkCode = "";
      selectedPlanId = null;
      plans = [];
      filteredPlans = [];
      networkNames = {};
    });

    try {
      final url = Uri.parse("$baseUrl/api/data/networks");
      final response = await http.get(url);

      final data = jsonDecode(response.body);

      if (data["status"] != true) {
        throw Exception(data["message"] ?? "Unable to fetch DATA networks");
      }

      final rawNetworks = data["networks"];

      if (rawNetworks is! List) {
        throw Exception("Invalid DATA network response");
      }

      final parsed = <String, String>{};

      for (final item in rawNetworks) {
        if (item is! Map) {
          continue;
        }

        final code = item["code"]?.toString().trim() ?? "";
        final name = item["name"]?.toString().trim() ?? "";

        if (code.isNotEmpty && name.isNotEmpty) {
          parsed[code] = name;
        }
      }

      if (!mounted) {
        return;
      }

      // Smile is offered through the existing data-network selector, but its
      // bundle catalogue and fulfilment are handled by the Smile/ClubKonnect
      // integration rather than Monnify's data-biller endpoint.
      final displayNetworks = <String, String>{
        ...parsed,
        _smileNetworkCode: 'Smile Data Bundle',
      };

      setState(() {
        networkNames = displayNetworks;

        if (parsed.isNotEmpty) {
          selectedNetworkCode = parsed.keys.first;
        } else {
          selectedNetworkCode = _smileNetworkCode;
        }
      });

      if (parsed.isNotEmpty) {
        await fetchPlans();
      }
    } catch (e) {
      debugPrint("[DATA] Error fetching Monnify networks: $e");

      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst("Exception: ", ""))),
      );
    } finally {
      if (!mounted) {
        return;
      }

      setState(() {
        loadingNetworks = false;
      });
    }
  }

  // ============================================================
  // MONNIFY DATA PLANS
  // ============================================================
  Future<void> fetchPlans() async {
    if (selectedNetworkCode.isEmpty) {
      return;
    }

    if (!mounted) {
      return;
    }

    setState(() {
      loadingPlans = true;
      plans = [];
      filteredPlans = [];
      selectedPlanId = null;
    });

    try {
      final url = Uri.parse(
        "$baseUrl/api/data/plans/${Uri.encodeComponent(selectedNetworkCode)}",
      );

      final response = await http.get(url);
      final data = jsonDecode(response.body);

      if (data["status"] != true) {
        throw Exception(data["message"] ?? "Unable to fetch data plans");
      }

      final rawPlans = data["plans"];

      if (rawPlans is! List) {
        throw Exception("Invalid data plan response");
      }

      final parsedPlans = rawPlans
          .whereType<Map>()
          .map<Map<String, dynamic>>((p) {
            return {
              "id": p["id"]?.toString() ?? p["code"]?.toString() ?? "",
              "code": p["code"]?.toString() ?? p["id"]?.toString() ?? "",
              "name":
                  p["name"]?.toString() ?? p["PRODUCT_NAME"]?.toString() ?? "",
              "price":
                  p["price"]?.toString() ??
                  p["PRODUCT_AMOUNT"]?.toString() ??
                  "",
              "priceType": p["priceType"],
              "validity": p["validity"]?.toString() ??
                  p["PRODUCT_VALIDITY"]?.toString() ?? "",
              "metadata": p["metadata"] ?? {},
            };
          })
          .where((p) => p["id"].toString().isNotEmpty)
          .toList();

      if (!mounted) {
        return;
      }

      setState(() {
        plans = parsedPlans;
      });

      _applyCategoryFilter();
    } catch (e) {
      debugPrint("[DATA] Error fetching Monnify plans: $e");

      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst("Exception: ", ""))),
      );
    } finally {
      if (!mounted) {
        return;
      }

      setState(() {
        loadingPlans = false;
      });
    }
  }

  void _applyCategoryFilter() {
    if (!mounted) {
      return;
    }

    if (activeCategory == "All") {
      setState(() {
        filteredPlans = List.from(plans);
      });
      return;
    }

    final category = activeCategory.toLowerCase();

    final result = plans.where((p) {
      final name = p["name"]?.toString().toLowerCase() ?? "";
      final validity = p["validity"]?.toString().toLowerCase() ?? "";
      final metadata = p["metadata"];
      final metadataMap = metadata is Map
          ? Map<String, dynamic>.from(metadata)
          : <String, dynamic>{};
      final productCategory =
          (metadataMap["productCategory"] ?? metadataMap["category"] ?? "")
              .toString().toLowerCase();
      final durationUnit =
          (metadataMap["durationUnit"] ?? metadataMap["validityUnit"] ?? "")
              .toString().toLowerCase();
      final combined = "$name $validity $productCategory $durationUnit";

      // ClubKonnect's plan feed does not consistently expose Monnify-style
      // metadata. Match explicit plan labels first, then use the published
      // validity text where it is clear. Unknown plans remain in All Plans.
      switch (category) {
        case "daily":
          return RegExp(r'\b(daily|1\s*day|24\s*hours?)\b')
                  .hasMatch(combined) ||
              (RegExp(r'\b1\b').hasMatch(validity) &&
                  (durationUnit.contains("day") || validity.contains("day")));
        case "weekly":
          return RegExp(r'\b(weekly|7\s*days?|1\s*week)\b')
              .hasMatch(combined);
        case "monthly":
          return RegExp(r'\b(monthly|28\s*days?|29\s*days?|30\s*days?|31\s*days?|1\s*month)\b')
              .hasMatch(combined);
        case "sme":
          return combined.contains("sme");
        case "awoof":
          return combined.contains("awoof") ||
              combined.contains("bonus") ||
              combined.contains("promo");
        case "direct":
          return combined.contains("direct");
        default:
          return name.contains(category) ||
              productCategory.contains(category) ||
              durationUnit.contains(category);
      }
    }).toList();

    setState(() {
      filteredPlans = result;
    });
  }

  @override
  void initState() {
    super.initState();
    fetchNetworks();
  }

  // ============================================================
  // WALLET PAYMENT
  // ============================================================
  Future<void> _handleWalletPayment() async {
    String enteredPin = "";
    final pinResult = await showDialog<PinVerificationResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PinEntryDialog(
        onCompleted: (pin) async {
          enteredPin = pin;
          return const PinVerificationResult(status: PinVerificationStatus.success);
        },
        onChangeMethod: () {},
      ),
    );
    if (!mounted || pinResult == null || !pinResult.isSuccess ||
        !RegExp(r'^\d{4}$').hasMatch(enteredPin)) return;
    await _payWithWallet(enteredPin);
  }

  Future<void> _payWithWallet(String transactionPin) async {
    if (phoneCtrl.text.trim().isEmpty || selectedPlanId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Select a plan and enter phone number")),
      );
      return;
    }

    if (selectedNetworkCode.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("Select a network first")));
      return;
    }

    setState(() => loading = true);

    try {
      final currentUser = FirebaseAuth.instance.currentUser;

      if (currentUser == null) {
        throw Exception("Please sign in again");
      }

      final userId = currentUser.uid;
      final idToken = await currentUser.getIdToken();
      if (idToken == null || idToken.isEmpty) {
        throw Exception("Authentication expired. Please sign in again.");
      }
      final url = Uri.parse("$baseUrl/api/data/wallet/pay-data");

      final selectedPlan = filteredPlans.firstWhere(
        (p) => p["id"] == selectedPlanId,
      );

      final response = await http.post(
        url,
        headers: {
          "Content-Type": "application/json",
          "Authorization": "Bearer $idToken",
        },
        body: jsonEncode({
          "userId": userId,
          "transactionPin": transactionPin,
          "phone": phoneCtrl.text.trim(),

          // IMPORTANT:
          // This is the actual Monnify biller code.
          "network": selectedNetworkCode,

          // This is the actual Monnify product code.
          "planId": selectedPlan["code"],
        }),
      );

      final data = jsonDecode(response.body);

      if (data["status"] == true) {
        if (data["pending"] == true) {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => DataProcessingScreen(
                requestId: data["requestId"],
                phone: phoneCtrl.text.trim(),
                planName: selectedPlan["name"],
                amount: selectedPlan["price"],
              ),
            ),
          );
        } else {
          showDataSuccessDialog(
            context: context,
            phone: phoneCtrl.text.trim(),
            planName: selectedPlan["name"],
            amount: selectedPlan["price"],
            message: data["message"]?.toString() ?? "Data purchase successful",
          );
        }
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(data["message"] ?? "Wallet payment failed")),
        );
      }
    } catch (e) {
      debugPrint("[DATA] Wallet pay error: $e");

      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst("Exception: ", ""))),
      );
    } finally {
      if (mounted) {
        setState(() => loading = false);
      }
    }
  }

  // ============================================================
  // CARD PAYMENT
  //
  // Existing card flow retained. The network saved to local
  // storage is now the Monnify biller code.
  // ============================================================
  Future<void> _payWithCard() async {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text("Card-funded data vending is not connected to a verified backend flow yet. Please use your GiftPay wallet."),
      ),
    );
  }

  @override
  void dispose() {
    phoneCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final currentThemeColor = _themeColorForNetwork(
      _networkNameForSelectedCode(),
    );

    final isWeb = MediaQuery.of(context).size.width > 600;

    return Scaffold(
      appBar: AppBar(
        title: const Text("Buy Data"),
        backgroundColor: currentThemeColor,
        foregroundColor: Colors.white,
      ),
      body: AppResponsiveLayout(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DataNetworkSection(
                selectedNetworkCode: selectedNetworkCode,
                networkNames: networkNames,
                onChanged: (value) async {
                  if (value == null || value.isEmpty) {
                    return;
                  }

                  if (value == _smileNetworkCode) {
                    await Navigator.pushNamed(context, '/smile-data');
                    return;
                  }

                  setState(() {
                    selectedNetworkCode = value;
                    selectedPlanId = null;
                    activeCategory = "All";
                    plans = [];
                    filteredPlans = [];
                  });

                  await fetchPlans();
                },
              ),

              const SizedBox(height: 20),

              if (loadingNetworks || loadingPlans) ...[
                const Center(child: CircularProgressIndicator()),
                const SizedBox(height: 20),
              ] else if (networkNames.isEmpty) ...[
                const Center(
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: Text(
                      "No DATA networks are currently available from the active bill-payment provider.",
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ] else if (plans.isEmpty) ...[
                const Center(
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: Text(
                      "No data plans are currently available for this biller.",
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ] else ...[
                if (plans.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      () {
                        final prices = plans
                            .map((p) => double.tryParse(p["price"]?.toString() ?? ""))
                            .whereType<double>()
                            .where((v) => v > 0)
                            .toList();
                        if (prices.isEmpty) return "Available data plans";
                        prices.sort();
                        final min = prices.first.toStringAsFixed(0);
                        final max = prices.last.toStringAsFixed(0);
                        return min == max
                            ? "Available plan price: ₦$min"
                            : "Available plan prices: ₦$min – ₦$max";
                      }(),
                      style: const TextStyle(color: Colors.white60, fontSize: 12),
                    ),
                  ),
                DataCategorySection(
                  activeCategory: activeCategory,
                  categories: categories,
                  themeColor: currentThemeColor,
                  onSelect: (cat) {
                    setState(() {
                      activeCategory = cat;
                      selectedPlanId = null;
                    });

                    _applyCategoryFilter();
                  },
                ),

                const SizedBox(height: 20),

                if (filteredPlans.isEmpty)
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: Text(
                        "No plans match this category.",
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                else
                  DataPlanGridSection(
                    plans: filteredPlans,
                    selectedPlanId: selectedPlanId,
                    themeColor: currentThemeColor,
                    isWeb: isWeb,
                    onSelect: (id) {
                      setState(() => selectedPlanId = id);
                    },
                  ),
              ],

              const SizedBox(height: 20),

              DataPaymentSection(
                phoneCtrl: phoneCtrl,
                payWithWallet: payWithWallet,
                themeColor: currentThemeColor,
                loading: loading,
                onPaymentMethodChanged: (value) {
                  setState(() => payWithWallet = value);
                },
                onPay: () {
                  if (payWithWallet) {
                    _handleWalletPayment();
                  } else {
                    _payWithCard();
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
