import 'dart:async';
import 'package:flutter/material.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import '../services/uqenio_api.dart';
import '../core/app_theme.dart';

class SubscriptionScreen extends StatefulWidget {
  const SubscriptionScreen({super.key, required this.api});
  final UqenioApi api;
  @override
  State<SubscriptionScreen> createState() => _SubscriptionScreenState();
}

class _SubscriptionScreenState extends State<SubscriptionScreen> {
  static const _ids = <String>{
    'uqenio_plus_monthly',
    'uqenio_pro_monthly',
    'uqenio_ultra_monthly',
  };
  final _store = InAppPurchase.instance;
  StreamSubscription<List<PurchaseDetails>>? _subscription;
  List<ProductDetails> _products = [];
  Map<String, dynamic>? _account;
  String? _error;
  bool _loading = true;
  bool _purchasing = false;

  @override
  void initState() {
    super.initState();
    _subscription = _store.purchaseStream.listen(_onPurchases, onError: (e) {
      if (mounted) setState(() { _error = e.toString(); _purchasing = false; });
    });
    _load();
  }

  Future<void> _load() async {
    try {
      final available = await _store.isAvailable();
      if (!available) throw Exception('Google Play Billing nie jest dostępny na tym urządzeniu.');
      final response = await _store.queryProductDetails(_ids);
      if (response.error != null) throw Exception(response.error!.message);
      final account = await widget.api.account();
      if (!mounted) return;
      setState(() { _products = response.productDetails; _account = account; });
      if (response.notFoundIDs.isNotEmpty) {
        setState(() => _error = 'Brak produktów w Google Play Console: ${response.notFoundIDs.join(", ")}');
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _buy(ProductDetails product) async {
    setState(() { _purchasing = true; _error = null; });
    final param = PurchaseParam(productDetails: product);
    final started = await _store.buyNonConsumable(purchaseParam: param);
    if (!started && mounted) setState(() { _purchasing = false; _error = 'Nie udało się rozpocząć zakupu.'; });
  }

  Future<void> _onPurchases(List<PurchaseDetails> purchases) async {
    for (final purchase in purchases) {
      if (purchase.status == PurchaseStatus.purchased || purchase.status == PurchaseStatus.restored) {
        try {
          await widget.api.verifyPurchase(
            productId: purchase.productID,
            purchaseToken: purchase.verificationData.serverVerificationData,
          );
          if (mounted) {
            setState(() { _purchasing = false; });
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Subskrypcja została aktywowana.')));
            await _load();
          }
        } catch (e) {
          if (mounted) setState(() { _purchasing = false; _error = 'Weryfikacja zakupu nie powiodła się: $e'; });
        }
      } else if (purchase.status == PurchaseStatus.error || purchase.status == PurchaseStatus.canceled) {
        if (mounted) setState(() { _purchasing = false; _error = purchase.error?.message ?? 'Zakup anulowany.'; });
      }
      if (purchase.pendingCompletePurchase) {
        await _store.completePurchase(purchase);
      }
    }
  }

  @override
  void dispose() { _subscription?.cancel(); super.dispose(); }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Plany UQENIO AI')),
    body: _loading ? const Center(child: CircularProgressIndicator()) : ListView(
      padding: const EdgeInsets.all(18),
      children: [
        if (_account != null) Card(child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Plan: ${(_account!['user']?['plan'] ?? 'free').toString().toUpperCase()}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 20)),
            const SizedBox(height: 8),
            Text('Wykorzystanie dzisiaj: ${_account!['usage']?['queries'] ?? 0} zapytań, ${_account!['usage']?['images'] ?? 0} obrazów'),
          ]),
        )),
        const SizedBox(height: 12),
        _plan('FREE', '0 zł', '10 zapytań dziennie • 3 obrazy dziennie'),
        _plan('PLUS', '14,99 zł / miesiąc', '30 zapytań dziennie • 10 obrazów dziennie • głos'),
        _plan('PRO', '29,99 zł / miesiąc', 'Bez limitu zapytań • 30 obrazów dziennie • głos • PDF'),
        _plan('ULTRA', '49,99 zł / miesiąc', 'Bez limitu zapytań i generowania obrazów'),
        if (_error != null) Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Text(_error!, style: const TextStyle(color: Colors.redAccent))),
        for (final product in _products)
          Padding(padding: const EdgeInsets.only(bottom: 10), child: FilledButton(
            onPressed: _purchasing ? null : () => _buy(product),
            style: FilledButton.styleFrom(backgroundColor: AppColors.violet, padding: const EdgeInsets.all(16)),
            child: Text(_purchasing ? 'Przetwarzanie...' : 'Kup ${product.title} • ${product.price}'),
          )),
        OutlinedButton.icon(onPressed: _purchasing ? null : () => _store.restorePurchases(), icon: const Icon(Icons.restore), label: const Text('Przywróć zakupy')),
      ],
    ),
  );

  Widget _plan(String name, String price, String details) => Card(
    child: ListTile(
      title: Text(name, style: const TextStyle(fontWeight: FontWeight.bold)),
      subtitle: Text(details),
      trailing: Text(price, textAlign: TextAlign.end),
    ),
  );
}
