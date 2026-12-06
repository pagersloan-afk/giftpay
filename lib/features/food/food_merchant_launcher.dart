import 'package:flutter/material.dart';
import 'package:utilityhub/features/food/food_merchant_access.dart';
import 'package:utilityhub/features/food/marketplace_seller_screen.dart';

Future<void> openFoodMerchantDashboard(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    final allowed = await FoodMerchantAccess.check();
    if (!context.mounted) return;
    if (!allowed) {
      await _showSellerApplication(context);
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const MarketplaceSellerScreen()),
    );
  } catch (e) {
    if (!context.mounted) return;
    messenger.showSnackBar(SnackBar(
      content: Text(e.toString().replaceFirst('Exception: ', '')),
      behavior: SnackBarBehavior.floating,
    ));
  }
}

const Map<String, String> _sellerCategories = {
  'food': 'Food & Restaurants',
  'fashion': 'Fashion & Lifestyle',
  'groceries': 'Groceries & Supermarket',
  'electronics': 'Electronics & Gadgets',
  'health_medical': 'Health & Medical',
  'home_living': 'Home & Living',
  'beauty': 'Beauty & Personal Care',
  'services': 'Services & Professionals',
  'automobiles': 'Automobiles & Vehicles',
};

Future<void> _showSellerApplication(BuildContext context) async {
  final owner = TextEditingController();
  final business = TextEditingController();
  final registrationNumber = TextEditingController();
  final phone = TextEditingController();
  final email = TextEditingController();
  final address = TextEditingController();
  final permit = TextEditingController();
  final description = TextEditingController();
  final formKey = GlobalKey<FormState>();

  String category = 'food';
  String sellerType = 'business';
  String businessType = 'sole_proprietorship';
  String registrationType = 'CAC';
  bool submitting = false;

  try {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) {
          final isPending = FoodMerchantAccess.applicationStatus == 'pending';
          final isBusiness = sellerType == 'business';
          final permitLabel = category == 'food'
              ? 'Food safety / operating permit number'
              : category == 'health_medical'
                  ? 'Healthcare / pharmacy licence or permit'
                  : category == 'automobiles'
                      ? 'Dealer / vehicle documentation reference (if applicable)'
                      : 'Regulatory permit or licence (if applicable)';
          return AlertDialog(
            title: Text(isPending ? 'Application under review' : 'Become a GiftPay Seller'),
            content: SizedBox(
              width: 540,
              child: isPending
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 18),
                      child: Text('Your seller application is awaiting review. GiftPay will verify your details and any category-specific requirements before activating your store.'),
                    )
                  : Form(
                      key: formKey,
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Align(
                              alignment: Alignment.centerLeft,
                              child: Text('Create a seller account to showcase products, manage listings and receive customer orders on GiftPay.'),
                            ),
                            const SizedBox(height: 16),
                            DropdownButtonFormField<String>(
                              value: sellerType,
                              isExpanded: true,
                              decoration: const InputDecoration(labelText: 'Seller account type *'),
                              items: const [
                                DropdownMenuItem(value: 'business', child: Text('Registered business')),
                                DropdownMenuItem(value: 'individual', child: Text('Individual seller')),
                              ],
                              onChanged: submitting ? null : (v) => setState(() => sellerType = v ?? 'business'),
                            ),
                            const SizedBox(height: 10),
                            DropdownButtonFormField<String>(
                              value: category,
                              isExpanded: true,
                              decoration: const InputDecoration(labelText: 'Business category *'),
                              items: _sellerCategories.entries.map((e) => DropdownMenuItem(value: e.key, child: Text(e.value))).toList(),
                              onChanged: submitting ? null : (v) => setState(() => category = v ?? 'food'),
                            ),
                            const SizedBox(height: 10),
                            TextFormField(
                              controller: owner,
                              textCapitalization: TextCapitalization.words,
                              decoration: const InputDecoration(labelText: 'Owner’s full legal name *'),
                              validator: (v) => (v == null || v.trim().length < 2) ? 'Enter the owner’s full legal name' : null,
                            ),
                            TextFormField(
                              controller: business,
                              textCapitalization: TextCapitalization.words,
                              decoration: InputDecoration(labelText: isBusiness ? 'Registered business / store name *' : 'Store / seller display name *'),
                              validator: (v) => (v == null || v.trim().length < 2) ? 'Enter a store or business name' : null,
                            ),
                            if (isBusiness) ...[
                              const SizedBox(height: 10),
                              DropdownButtonFormField<String>(
                                value: businessType,
                                isExpanded: true,
                                decoration: const InputDecoration(labelText: 'Business structure *'),
                                items: const [
                                  DropdownMenuItem(value: 'sole_proprietorship', child: Text('Sole proprietorship')),
                                  DropdownMenuItem(value: 'partnership', child: Text('Partnership')),
                                  DropdownMenuItem(value: 'limited_company', child: Text('Limited company')),
                                  DropdownMenuItem(value: 'other', child: Text('Other registered structure')),
                                ],
                                onChanged: submitting ? null : (v) => setState(() => businessType = v ?? 'sole_proprietorship'),
                              ),
                              const SizedBox(height: 10),
                              DropdownButtonFormField<String>(
                                value: registrationType,
                                isExpanded: true,
                                decoration: const InputDecoration(labelText: 'Registration authority *'),
                                items: const [
                                  DropdownMenuItem(value: 'CAC', child: Text('Corporate Affairs Commission (CAC)')),
                                  DropdownMenuItem(value: 'government', child: Text('Other government authority')),
                                  DropdownMenuItem(value: 'other', child: Text('Other')),
                                ],
                                onChanged: submitting ? null : (v) => setState(() => registrationType = v ?? 'CAC'),
                              ),
                              TextFormField(
                                controller: registrationNumber,
                                textCapitalization: TextCapitalization.characters,
                                decoration: const InputDecoration(labelText: 'Business registration number *'),
                                validator: (v) => (v == null || v.trim().length < 3) ? 'Enter a valid registration number' : null,
                              ),
                            ],
                            const SizedBox(height: 10),
                            TextFormField(
                              controller: phone,
                              keyboardType: TextInputType.phone,
                              decoration: const InputDecoration(labelText: 'Business / seller phone number *'),
                              validator: (v) => (v == null || v.trim().length < 7) ? 'Enter a valid phone number' : null,
                            ),
                            TextFormField(
                              controller: email,
                              keyboardType: TextInputType.emailAddress,
                              decoration: const InputDecoration(labelText: 'Business email (optional)'),
                              validator: (v) {
                                final value = v?.trim() ?? '';
                                if (value.isEmpty) return null;
                                return RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(value) ? null : 'Enter a valid email';
                              },
                            ),
                            TextFormField(
                              controller: address,
                              minLines: 2,
                              maxLines: 3,
                              decoration: const InputDecoration(labelText: 'Business / operating address *'),
                              validator: (v) => (v == null || v.trim().length < 5) ? 'Enter the full address' : null,
                            ),
                            const SizedBox(height: 10),
                            TextFormField(
                              controller: permit,
                              decoration: InputDecoration(labelText: '$permitLabel (optional)'),
                            ),
                            TextFormField(
                              controller: description,
                              maxLines: 3,
                              maxLength: 1000,
                              decoration: const InputDecoration(labelText: 'Store description (optional)'),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Submitting an application does not automatically activate your store. GiftPay reviews seller identity, business details and category-specific requirements.',
                              style: TextStyle(fontSize: 12, color: Colors.grey),
                            ),
                          ],
                        ),
                      ),
                    ),
            ),
            actions: [
              TextButton(
                onPressed: submitting ? null : () => Navigator.pop(dialogContext),
                child: Text(isPending ? 'Close' : 'Cancel'),
              ),
              if (!isPending)
                FilledButton(
                  onPressed: submitting ? null : () async {
                    if (!(formKey.currentState?.validate() ?? false)) return;
                    setState(() => submitting = true);
                    try {
                      final message = await FoodMerchantAccess.apply(
                        legalOwnerName: owner.text,
                        businessName: business.text,
                        businessCategory: category,
                        sellerType: sellerType,
                        businessType: businessType,
                        registrationType: registrationType,
                        registrationNumber: registrationNumber.text,
                        phone: phone.text,
                        businessEmail: email.text,
                        address: address.text,
                        regulatoryPermitNumber: permit.text,
                        description: description.text,
                      );
                      if (!dialogContext.mounted) return;
                      Navigator.pop(dialogContext);
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
                    } catch (e) {
                      if (!dialogContext.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
                      setState(() => submitting = false);
                    }
                  },
                  child: Text(submitting ? 'Submitting…' : 'Submit application'),
                ),
            ],
          );
        },
      ),
    );
  } finally {
    for (final c in [owner, business, registrationNumber, phone, email, address, permit, description]) {
      c.dispose();
    }
  }
}
