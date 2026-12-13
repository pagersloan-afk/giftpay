import 'package:flutter/material.dart';
import 'package:utilityhub/features/food/food_merchant_access.dart';
import 'package:utilityhub/features/food/marketplace_seller_screen.dart';
import 'package:utilityhub/features/food/food_merchant_screen.dart';

const Map<String, String> _sellerCategories = {
  'food': 'Food & Restaurants', 'fashion': 'Fashion & Lifestyle',
  'groceries': 'Groceries & Supermarket', 'electronics': 'Electronics & Gadgets',
  'health_medical': 'Health & Medical', 'home_living': 'Home & Living',
  'beauty': 'Beauty & Personal Care', 'services': 'Services & Professionals',
  'automobiles': 'Automobiles & Vehicles',
};

Future<void> openFoodMerchantDashboard(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    final allowed = await FoodMerchantAccess.check();
    if (!context.mounted) return;
    if (!allowed) {
      await _showSellerApplication(context);
      return;
    }
    await _showStorefrontChooser(context);
  } catch (e) {
    if (!context.mounted) return;
    messenger.showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), behavior: SnackBarBehavior.floating));
  }
}

Future<void> _openSelectedStorefront(BuildContext context, Map<String, dynamic> store) async {
  FoodMerchantAccess.selectStorefront(store);
  final isFood = FoodMerchantAccess.businessCategory == 'food';
  await Navigator.of(context).push(MaterialPageRoute(
    builder: (_) => isFood ? const FoodMerchantScreen() : const MarketplaceSellerScreen(),
  ));
}

Future<void> _showStorefrontChooser(BuildContext context) async {
  final approved = FoodMerchantAccess.storefronts.where((s) => s['status'] == 'approved' && s['isActive'] != false).toList();
  final pending = FoodMerchantAccess.storefronts.where((s) => s['status'] == 'pending').toList();
  await showModalBottomSheet<void>(
    context: context, isScrollControlled: true, backgroundColor: const Color(0xFF111827),
    builder: (sheetContext) => SafeArea(child: Padding(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 24),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Your GiftPay storefronts', style: TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        const Text('Choose which business you want to manage. All storefronts share your GiftPay merchant account.', style: TextStyle(color: Colors.white70)),
        const SizedBox(height: 14),
        for (final store in approved) Card(color: const Color(0xFF1F2937), child: ListTile(
          leading: const Icon(Icons.storefront, color: Color(0xFF67E8F9)),
          title: Text('${store['storeName'] ?? 'My Store'}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
          subtitle: Text('${store['categoryName'] ?? store['category'] ?? ''}', style: const TextStyle(color: Colors.white70)),
          trailing: const Icon(Icons.chevron_right, color: Colors.white70),
          onTap: () { Navigator.pop(sheetContext); _openSelectedStorefront(context, store); },
        )),
        for (final store in pending) ListTile(
          leading: const Icon(Icons.hourglass_top, color: Colors.amber),
          title: Text('${store['storeName'] ?? 'Storefront'}', style: const TextStyle(color: Colors.white)),
          subtitle: Text('${store['categoryName'] ?? store['category'] ?? ''} · Awaiting approval', style: const TextStyle(color: Colors.white70)),
        ),
        const SizedBox(height: 10),
        SizedBox(width: double.infinity, child: OutlinedButton.icon(
          icon: const Icon(Icons.add_business), label: const Text('Apply for another storefront'),
          onPressed: () { Navigator.pop(sheetContext); _showSellerApplication(context, additional: true); },
        )),
      ]),
    )),
  );
}

Future<void> _showSellerApplication(BuildContext context, {bool additional = false}) async {
  final owner = TextEditingController();
  final registrationNumber = TextEditingController();
  final phone = TextEditingController();
  final email = TextEditingController();
  final address = TextEditingController();
  final formKey = GlobalKey<FormState>();
  final selected = <String>{if (!additional) 'food'};
  final storeNames = <String, TextEditingController>{};
  final permits = <String, TextEditingController>{};
  final descriptions = <String, TextEditingController>{};
  for (final category in _sellerCategories.keys) {
    storeNames[category] = TextEditingController();
    permits[category] = TextEditingController();
    descriptions[category] = TextEditingController();
  }
  String sellerType = 'business';
  String businessType = 'sole_proprietorship';
  String registrationType = 'CAC';
  bool submitting = false;

  try {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(builder: (context, setState) {
        final isBusiness = sellerType == 'business';
        final isPending = !additional && FoodMerchantAccess.applicationStatus == 'pending';
        return AlertDialog(
          backgroundColor: const Color(0xFF050505),
          surfaceTintColor: Colors.transparent,
          elevation: 24,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: Color(0xFF374151), width: 1),
          ),
          title: Text(
            isPending ? 'Applications under review' : 'Become a GiftPay Seller',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 23,
              fontWeight: FontWeight.w700,
            ),
          ),
          contentTextStyle: const TextStyle(color: Colors.white70),
          content: Theme(
            data: Theme.of(context).copyWith(
              brightness: Brightness.dark,
              canvasColor: const Color(0xFF111827),
              colorScheme: const ColorScheme.dark(
                primary: Color(0xFF38BDF8),
                secondary: Color(0xFF38BDF8),
                surface: Color(0xFF111827),
                onSurface: Colors.white,
              ),
              inputDecorationTheme: InputDecorationTheme(
                filled: true,
                fillColor: const Color(0xFF111827),
                labelStyle: const TextStyle(color: Colors.white70),
                hintStyle: const TextStyle(color: Colors.white38),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: Color(0xFF4B5563)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: Color(0xFF38BDF8), width: 1.5),
                ),
                errorBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: Colors.redAccent),
                ),
                focusedErrorBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: Colors.redAccent, width: 1.5),
                ),
              ),
              textTheme: Theme.of(context).textTheme.apply(
                bodyColor: Colors.white,
                displayColor: Colors.white,
              ),
            ),
            child: SizedBox(
            width: 580,
            child: isPending
                ? const Padding(padding: EdgeInsets.symmetric(vertical: 18), child: Text('Your storefront applications are awaiting review. GiftPay reviews each category independently.'))
                : Form(
                    key: formKey,
                    child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const Align(alignment: Alignment.centerLeft, child: Text('Create one GiftPay merchant account and apply for one or more separate storefronts. Each storefront has its own name and approval status.')),
                      const SizedBox(height: 14),
                      DropdownButtonFormField<String>(
                        value: sellerType, isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Seller account type *'),
                        items: const [DropdownMenuItem(value: 'business', child: Text('Registered business')), DropdownMenuItem(value: 'individual', child: Text('Individual seller'))],
                        onChanged: submitting ? null : (v) => setState(() => sellerType = v ?? 'business'),
                      ),
                      if (isBusiness) ...[
                        const SizedBox(height: 10),
                        DropdownButtonFormField<String>(
                          value: businessType, isExpanded: true,
                          decoration: const InputDecoration(labelText: 'Business structure *'),
                          items: const [DropdownMenuItem(value: 'sole_proprietorship', child: Text('Sole proprietorship')), DropdownMenuItem(value: 'partnership', child: Text('Partnership')), DropdownMenuItem(value: 'limited_company', child: Text('Limited company')), DropdownMenuItem(value: 'other', child: Text('Other registered structure'))],
                          onChanged: submitting ? null : (v) => setState(() => businessType = v ?? 'sole_proprietorship'),
                        ),
                        const SizedBox(height: 10),
                        DropdownButtonFormField<String>(
                          value: registrationType, isExpanded: true,
                          decoration: const InputDecoration(labelText: 'Registration authority *'),
                          items: const [DropdownMenuItem(value: 'CAC', child: Text('Corporate Affairs Commission (CAC)')), DropdownMenuItem(value: 'government', child: Text('Other government authority')), DropdownMenuItem(value: 'other', child: Text('Other'))],
                          onChanged: submitting ? null : (v) => setState(() => registrationType = v ?? 'CAC'),
                        ),
                        TextFormField(controller: registrationNumber, textCapitalization: TextCapitalization.characters, decoration: const InputDecoration(labelText: 'Business registration number *'), validator: (v) => (v == null || v.trim().length < 3) ? 'Enter a valid registration number' : null),
                      ],
                      const SizedBox(height: 10),
                      TextFormField(controller: owner, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(labelText: 'Owner’s full legal name *'), validator: (v) => (v == null || v.trim().length < 2) ? 'Enter the owner’s full legal name' : null),
                      TextFormField(controller: phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Business / seller phone number *'), validator: (v) => (v == null || v.trim().length < 7) ? 'Enter a valid phone number' : null),
                      TextFormField(controller: email, keyboardType: TextInputType.emailAddress, decoration: const InputDecoration(labelText: 'Business email (optional)'), validator: (v) { final x = v?.trim() ?? ''; return x.isEmpty || RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(x) ? null : 'Enter a valid email'; }),
                      TextFormField(controller: address, minLines: 2, maxLines: 3, decoration: const InputDecoration(labelText: 'Registered / operating business address *'), validator: (v) => (v == null || v.trim().length < 5) ? 'Enter the full address' : null),
                      const SizedBox(height: 18),
                      const Align(alignment: Alignment.centerLeft, child: Text('Select storefront categories', style: TextStyle(fontWeight: FontWeight.w700))),
                      const SizedBox(height: 8),
                      Wrap(spacing: 8, runSpacing: 4, children: _sellerCategories.entries.map((entry) => FilterChip(
                        label: Text(entry.value), selected: selected.contains(entry.key),
                        onSelected: submitting ? null : (checked) => setState(() { checked ? selected.add(entry.key) : selected.remove(entry.key); }),
                      )).toList()),
                      if (selected.isEmpty) const Align(alignment: Alignment.centerLeft, child: Text('Select at least one storefront category.', style: TextStyle(color: Colors.red, fontSize: 12))),
                      for (final category in _sellerCategories.keys.where(selected.contains)) ...[
                        const Divider(height: 24),
                        Align(alignment: Alignment.centerLeft, child: Text(_sellerCategories[category]!, style: const TextStyle(fontWeight: FontWeight.w700))),
                        TextFormField(controller: storeNames[category], textCapitalization: TextCapitalization.words, decoration: const InputDecoration(labelText: 'Storefront name *', hintText: 'e.g. ABC Motors'), validator: (v) => selected.contains(category) && (v == null || v.trim().length < 2) ? 'Enter this storefront name' : null),
                        TextField(controller: permits[category], decoration: InputDecoration(labelText: category == 'food' ? 'Food safety / operating permit (if applicable)' : category == 'health_medical' ? 'Healthcare / pharmacy licence' : category == 'automobiles' ? 'Dealer / vehicle documentation reference' : 'Category permit / licence (if applicable)')),
                        TextField(controller: descriptions[category], maxLines: 2, decoration: const InputDecoration(labelText: 'Storefront description (optional)')),
                      ],
                      const SizedBox(height: 10),
                      const Text('Each storefront is reviewed separately. Approved storefronts can be managed independently under this one GiftPay merchant account.', style: TextStyle(fontSize: 12, color: Colors.white60)),
                    ])),
                  ),
            ),
          ),
          actions: [
            TextButton(onPressed: submitting ? null : () => Navigator.pop(dialogContext), style: TextButton.styleFrom(foregroundColor: const Color(0xFF7DD3FC)), child: Text(isPending ? 'Close' : 'Cancel')),
            if (!isPending) FilledButton(
              onPressed: submitting ? null : () async {
                if (selected.isEmpty || !(formKey.currentState?.validate() ?? false)) return;
                setState(() => submitting = true);
                try {
                  final stores = selected.map((category) => <String, String>{
                    'category': category, 'storeName': storeNames[category]!.text.trim(),
                    'regulatoryPermitNumber': permits[category]!.text.trim(), 'description': descriptions[category]!.text.trim(),
                  }).toList();
                  final message = await FoodMerchantAccess.apply(
                    legalOwnerName: owner.text, sellerType: sellerType, businessType: businessType,
                    registrationType: registrationType, registrationNumber: registrationNumber.text,
                    phone: phone.text, businessEmail: email.text, address: address.text, storefronts: stores,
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
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFF075985), foregroundColor: Colors.white),
              child: Text(submitting ? 'Submitting…' : 'Submit storefront applications'),
            ),
          ],
        );
      }),
    );
  } finally {
    for (final c in [...storeNames.values, ...permits.values, ...descriptions.values, owner, registrationNumber, phone, email, address]) { c.dispose(); }
  }
}
