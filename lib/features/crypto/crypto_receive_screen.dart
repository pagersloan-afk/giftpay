import 'package:barcode_widget/barcode_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:utilityhub/core/widgets/crypto_responsive_content.dart';
import 'package:utilityhub/features/crypto/data/crypto_api_service.dart';

class CryptoReceiveScreen extends StatefulWidget {
  final List<String> assets;
  final String? initialAsset;
  const CryptoReceiveScreen({super.key, required this.assets, this.initialAsset});
  @override
  State<CryptoReceiveScreen> createState() => _CryptoReceiveScreenState();
}
class _CryptoReceiveScreenState extends State<CryptoReceiveScreen> {
  late String _asset;
  bool _loading = false;
  Map<String, dynamic>? _result;
  String? _error;
  @override
  void initState() { super.initState(); _asset = widget.initialAsset ?? (widget.assets.isNotEmpty ? widget.assets.first : 'BTC'); }
  Future<void> _loadAddress() async {
    setState(() { _loading = true; _error = null; _result = null; });
    try {
      final raw = await CryptoApiService.getReceiveAddress(_asset);
      final data = raw is Map ? Map<String,dynamic>.from(raw) : <String,dynamic>{};
      if (data['address'] == null || data['address'].toString().isEmpty) throw Exception('Busha did not return a deposit address.');
      if (mounted) setState(() => _result = data);
    } catch (e) { if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', '')); }
    finally { if (mounted) setState(() => _loading = false); }
  }
  void _copy(String text, String what) { Clipboard.setData(ClipboardData(text:text)); ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$what copied'))); }
  @override
  Widget build(BuildContext context) {
    return Scaffold(backgroundColor:const Color(0xFF0D1117),appBar:AppBar(title:const Text('Receive crypto'),backgroundColor:const Color(0xFF111820)),
      body:CryptoResponsiveContent(child:ListView(padding:const EdgeInsets.only(bottom:24),children:[
        const Text('Select asset',style:TextStyle(color:Colors.white70)),const SizedBox(height:8),
        DropdownButtonFormField<String>(value:_asset,dropdownColor:const Color(0xFF17212C),decoration:const InputDecoration(border:OutlineInputBorder()),items:widget.assets.toSet().map((a)=>DropdownMenuItem(value:a,child:Text(a,style:const TextStyle(color:Colors.white)))).toList(),onChanged:(v){if(v!=null)setState(()=>_asset=v);}),
        const SizedBox(height:14),FilledButton.icon(onPressed:_loading?null:_loadAddress,icon:_loading?const SizedBox(width:18,height:18,child:CircularProgressIndicator(strokeWidth:2)):const Icon(Icons.qr_code_2),label:Text(_loading?'Loading address…':'Get receive address')),
        if(_error!=null)Padding(padding:const EdgeInsets.only(top:12),child:Text(_error!,style:const TextStyle(color:Colors.redAccent))),
        if(_result!=null)...[
          const SizedBox(height:16),Container(padding:const EdgeInsets.all(14),decoration:BoxDecoration(color:Colors.orange.withOpacity(.12),borderRadius:BorderRadius.circular(14),border:Border.all(color:Colors.orangeAccent.withOpacity(.5))),child:const Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Row(children:[Icon(Icons.warning_amber,color:Colors.orangeAccent),SizedBox(width:8),Expanded(child:Text('Deposit address preview only',style:TextStyle(color:Colors.orangeAccent,fontWeight:FontWeight.bold)))]),SizedBox(height:8),Text('This is a business-profile address and may be shared. GiftPay cannot attribute a deposit to your account or credit your crypto balance automatically. Do not send funds to this address until GiftPay confirms customer-specific address or unique memo/tag support.',style:TextStyle(color:Colors.orangeAccent,height:1.4))])),
          const SizedBox(height:16),Card(color:const Color(0xFF151F29),child:Padding(padding:const EdgeInsets.all(16),child:Column(children:[
            if((_result!['network']??'').toString().isNotEmpty)Text('Network: ${_result!['network']}',style:const TextStyle(color:Colors.white70)),
            const SizedBox(height:12),Container(color:Colors.white,padding:const EdgeInsets.all(10),child:BarcodeWidget(barcode:Barcode.qrCode(),data:_result!['address'].toString(),width:190,height:190)),
            const SizedBox(height:12),const Text('Deposit address',style:TextStyle(color:Colors.white70)),const SizedBox(height:8),SelectableText(_result!['address'].toString(),textAlign:TextAlign.center,style:const TextStyle(color:Colors.white,fontWeight:FontWeight.w600)),
            const SizedBox(height:8),OutlinedButton.icon(onPressed:()=>_copy(_result!['address'].toString(),'Address'),icon:const Icon(Icons.copy),label:const Text('Copy address')),
            if((_result!['memo']??'').toString().isNotEmpty)...[const Divider(color:Colors.white24),const Text('Memo / tag (required by some networks)',style:TextStyle(color:Colors.white70)),SelectableText(_result!['memo'].toString(),style:const TextStyle(color:Colors.white)),TextButton.icon(onPressed:()=>_copy(_result!['memo'].toString(),'Memo'),icon:const Icon(Icons.copy),label:const Text('Copy memo'))],
          ]))),
        ],
        const SizedBox(height:14),const Text('Never send an asset on a different network. A network mismatch may result in permanent loss of funds.',style:TextStyle(color:Colors.white54,height:1.4)),
      ])));
  }
}
