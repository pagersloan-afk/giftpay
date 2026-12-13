import 'package:flutter/material.dart';

import '../services/food_merchant_admin_api.dart';

class FoodMerchantAdminPage extends StatefulWidget {
  const FoodMerchantAdminPage({super.key});

  @override
  State<FoodMerchantAdminPage> createState() => _FoodMerchantAdminPageState();
}

class _FoodMerchantAdminPageState extends State<FoodMerchantAdminPage> {
  String _status = 'pending';
  late Future<List<Map<String, dynamic>>> _applications;

  @override
  void initState() {
    super.initState();
    _applications = _load();
  }

  Future<List<Map<String, dynamic>>> _load() {
    return FoodMerchantAdminApi.listApplications(status: _status);
  }

  void _refresh() {
    setState(() => _applications = _load());
  }

  Future<void> _openReview(Map<String, dynamic> application) async {
    final reviewed = await showDialog<bool>(
      context: context,
      builder: (_) => _StorefrontReviewDialog(application: application),
    );
    if (reviewed == true && mounted) _refresh();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF5F7FB),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Merchant Storefront Applications',
                        style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold),
                      ),
                      SizedBox(height: 6),
                      Text(
                        'Review each business storefront independently. One merchant may have multiple category applications.',
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Refresh applications',
                  onPressed: _refresh,
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Wrap(
              spacing: 8,
              children: [
                _filter('pending', 'Pending'),
                _filter('approved', 'Approved'),
                _filter('rejected', 'Rejected'),
                _filter('all', 'All'),
              ],
            ),
            const SizedBox(height: 16),
            Expanded(
              child: FutureBuilder<List<Map<String, dynamic>>>(
                future: _applications,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snapshot.hasError) {
                    return _MessageState(
                      icon: Icons.cloud_off_outlined,
                      message: 'Unable to load storefront applications.\n${snapshot.error}',
                      action: _refresh,
                    );
                  }
                  final applications = snapshot.data ?? const [];
                  if (applications.isEmpty) {
                    return _MessageState(
                      icon: Icons.inbox_outlined,
                      message: 'No ${_status == 'all' ? '' : '$_status '}storefront applications found.',
                      action: _refresh,
                    );
                  }
                  return RefreshIndicator(
                    onRefresh: () async {
                      _refresh();
                      try {
                        await _applications;
                      } catch (_) {
                        // The FutureBuilder displays the request error.
                      }
                    },
                    child: ListView.separated(
                      physics: const AlwaysScrollableScrollPhysics(),
                      itemCount: applications.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (context, index) {
                        final data = applications[index];
                        final category = (data['categoryName'] ?? data['category'] ?? 'Marketplace').toString();
                        final storeName = (data['storeName'] ?? 'Unnamed storefront').toString();
                        final owner = (data['legalOwnerName'] ?? 'Unknown owner').toString();
                        final status = (data['status'] ?? 'pending').toString();
                        return Card(
                          elevation: 1,
                          color: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: BorderSide(color: Colors.blueGrey.shade50),
                          ),
                          child: ListTile(
                            contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                            leading: CircleAvatar(
                              backgroundColor: const Color(0xFFEAF2FF),
                              child: Icon(_categoryIcon(data['category']?.toString()), color: const Color(0xFF174EA6)),
                            ),
                            title: Text(storeName, style: const TextStyle(fontWeight: FontWeight.w700)),
                            subtitle: Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text(
                                '$category  •  $owner\n${data['phone'] ?? '-'}  •  ${data['registrationNumber'] ?? 'Individual seller'}',
                              ),
                            ),
                            isThreeLine: true,
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _StatusChip(status: status),
                                const SizedBox(width: 8),
                                const Icon(Icons.chevron_right, color: Colors.blueGrey),
                              ],
                            ),
                            onTap: () => _openReview(data),
                          ),
                        );
                      },
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _filter(String value, String label) {
    final selected = _status == value;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) {
        if (_status == value) return;
        setState(() {
          _status = value;
          _applications = _load();
        });
      },
    );
  }

  IconData _categoryIcon(String? category) {
    switch (category) {
      case 'food': return Icons.restaurant;
      case 'fashion': return Icons.checkroom;
      case 'groceries': return Icons.shopping_basket;
      case 'electronics': return Icons.devices;
      case 'health_medical': return Icons.medical_services;
      case 'home_living': return Icons.chair;
      case 'beauty': return Icons.spa;
      case 'services': return Icons.handyman;
      case 'automobiles': return Icons.directions_car;
      default: return Icons.storefront;
    }
  }
}

class _MessageState extends StatelessWidget {
  final IconData icon;
  final String message;
  final VoidCallback action;

  const _MessageState({
    required this.icon,
    required this.message,
    required this.action,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 42, color: Colors.blueGrey),
          const SizedBox(height: 12),
          Text(message, textAlign: TextAlign.center),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: action,
            icon: const Icon(Icons.refresh),
            label: const Text('Try again'),
          ),
        ],
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  final String status;
  const _StatusChip({required this.status});

  @override
  Widget build(BuildContext context) {
    final color = status == 'approved'
        ? Colors.green
        : status == 'rejected'
            ? Colors.red
            : Colors.orange;
    return Chip(
      label: Text(
        status.toUpperCase(),
        style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 11),
      ),
      backgroundColor: color.withOpacity(.10),
      side: BorderSide.none,
      visualDensity: VisualDensity.compact,
    );
  }
}

class _StorefrontReviewDialog extends StatefulWidget {
  final Map<String, dynamic> application;
  const _StorefrontReviewDialog({required this.application});

  @override
  State<_StorefrontReviewDialog> createState() => _StorefrontReviewDialogState();
}

class _StorefrontReviewDialogState extends State<_StorefrontReviewDialog> {
  final _notes = TextEditingController();
  bool _registrationChecked = false;
  bool _permitChecked = false;
  bool _saving = false;
  String? _error;

  Map<String, dynamic> get _data => widget.application;

  bool get _isBusiness => (_data['sellerType'] ?? 'business') == 'business';

  bool get _permitRequired =>
      const {'food', 'health_medical', 'automobiles'}.contains(_data['category']);

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  Future<void> _review(String decision) async {
    final notes = _notes.text.trim();
    if (decision == 'rejected' && notes.isEmpty) {
      setState(() => _error = 'Enter a reason before rejecting this application.');
      return;
    }
    if (decision == 'approved' &&
        ((_isBusiness && !_registrationChecked) ||
            (_permitRequired && !_permitChecked))) {
      setState(() => _error = 'Complete the required verification checklist before approval.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final result = await FoodMerchantAdminApi.reviewCategoryApplication(
        applicationId: (_data['id'] ?? '').toString(),
        decision: decision,
        registrationChecked: _registrationChecked,
        categoryPermitChecked: _permitChecked,
        notes: notes,
        legacyFoodMerchant: _data['legacy'] == true,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
      final emailStatus = decision == 'approved'
          ? (result.emailSent == true
              ? ' Approval email sent.'
              : ' Approval succeeded; email delivery could not be confirmed.')
          : '';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${result.message}$emailStatus')),
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceFirst('Exception: ', '');
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = (_data['status'] ?? 'pending').toString();
    final verification = _data['verification'] is Map
        ? Map<String, dynamic>.from(_data['verification'] as Map)
        : <String, dynamic>{};
    final storeName = (_data['storeName'] ?? 'Unnamed storefront').toString();
    final category = (_data['categoryName'] ?? _data['category'] ?? 'Marketplace').toString();

    return Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760, maxHeight: 780),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '$storeName — $category',
                      style: const TextStyle(fontSize: 21, fontWeight: FontWeight.bold),
                    ),
                  ),
                  _StatusChip(status: status),
                ],
              ),
              const SizedBox(height: 16),
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _section('Merchant & storefront', [
                        _line('Storefront name', _data['storeName']),
                        _line('Category', category),
                        _line('Legal owner', _data['legalOwnerName']),
                        _line('Seller type', _data['sellerType']),
                        _line('Business structure', _data['businessType']),
                        _line('Description', _data['description']),
                      ]),
                      _section('Registration', [
                        _line('Registration authority', _data['registrationType']),
                        _line('Registration number', _data['registrationNumber']),
                        _line('Category permit / licence', _data['regulatoryPermitNumber']),
                      ]),
                      _section('Contact & location', [
                        _line('Phone', _data['phone']),
                        _line('Business email', _data['businessEmail']),
                        _line('Physical address', _data['address']),
                      ]),
                      if (status == 'pending') ...[
                        const Divider(height: 28),
                        const Text('Verification checklist', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                        if (_isBusiness)
                          CheckboxListTile(
                            value: _registrationChecked,
                            onChanged: _saving ? null : (v) => setState(() => _registrationChecked = v ?? false),
                            contentPadding: EdgeInsets.zero,
                            title: const Text('I have independently checked the business registration details.'),
                          ),
                        if (_permitRequired)
                          CheckboxListTile(
                            value: _permitChecked,
                            onChanged: _saving ? null : (v) => setState(() => _permitChecked = v ?? false),
                            contentPadding: EdgeInsets.zero,
                            title: Text('I have checked the ${category.toLowerCase()} permit / regulatory documentation.'),
                          ),
                        if (!_isBusiness && !_permitRequired)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 8),
                            child: Text('No additional category-specific verification checkbox is required for this application.'),
                          ),
                        TextField(
                          controller: _notes,
                          maxLines: 3,
                          enabled: !_saving,
                          decoration: const InputDecoration(
                            labelText: 'Review notes / rejection reason',
                            border: OutlineInputBorder(),
                            alignLabelWithHint: true,
                          ),
                        ),
                        if (_error != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: Text(_error!, style: const TextStyle(color: Colors.red)),
                          ),
                      ] else if ((verification['reviewNotes'] ?? '').toString().isNotEmpty)
                        Text('Review notes: ${verification['reviewNotes']}'),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _saving ? null : () => Navigator.pop(context, false),
                    child: const Text('Close'),
                  ),
                  if (status == 'pending') ...[
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: _saving ? null : () => _review('rejected'),
                      style: OutlinedButton.styleFrom(foregroundColor: Colors.red),
                      child: const Text('Reject'),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: _saving ? null : () => _review('approved'),
                      style: ElevatedButton.styleFrom(backgroundColor: Colors.green, foregroundColor: Colors.white),
                      child: _saving
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : const Text('Approve'),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _section(String title, List<Widget> children) => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            ...children,
          ],
        ),
      );

  Widget _line(String label, dynamic value) {
    final text = (value ?? '').toString().trim();
    if (text.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 190, child: Text('$label:', style: const TextStyle(color: Colors.black54))),
          Expanded(child: Text(text)),
        ],
      ),
    );
  }
}
