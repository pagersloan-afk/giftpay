import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Collects a 4-digit GiftPay transaction PIN. PIN validation is performed by
/// the authenticated backend as part of the trade execution request.
class CryptoPinDialog extends StatefulWidget {
  const CryptoPinDialog({super.key});
  @override
  State<CryptoPinDialog> createState() => _CryptoPinDialogState();
}

class _CryptoPinDialogState extends State<CryptoPinDialog> {
  String _pin = '';
  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF111820),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 24, 22, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.lock_outline, color: Color(0xFF20C997), size: 32),
            const SizedBox(height: 10),
            const Text(
              'Confirm transaction PIN',
              style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Enter your 4-digit PIN to authorize this trade.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(
                4,
                (i) => Container(
                  margin: const EdgeInsets.symmetric(horizontal: 9),
                  width: 15,
                  height: 15,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i < _pin.length
                        ? const Color(0xFF20C997)
                        : Colors.white24,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 20),
            GridView.count(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisCount: 3,
              mainAxisSpacing: 9,
              crossAxisSpacing: 9,
              childAspectRatio: 1.5,
              children: [
                for (final digit in [
                  '1',
                  '2',
                  '3',
                  '4',
                  '5',
                  '6',
                  '7',
                  '8',
                  '9',
                  '',
                  '0',
                  '⌫',
                ])
                  if (digit.isEmpty)
                    const SizedBox.shrink()
                  else
                    InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () {
                        HapticFeedback.lightImpact();
                        if (digit == '⌫') {
                          if (_pin.isNotEmpty)
                            setState(
                              () => _pin = _pin.substring(0, _pin.length - 1),
                            );
                        } else if (_pin.length < 4)
                          setState(() => _pin += digit);
                        if (_pin.length == 4) {
                          Navigator.of(context).pop(_pin);
                        }
                      },
                      child: Container(
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: const Color(0xFF26313D),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          digit,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 20,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
              ],
            ),
            const SizedBox(height: 12),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text(
                'Cancel',
                style: TextStyle(color: Colors.white70),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
