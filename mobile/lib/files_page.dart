import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

class FilesPage extends StatefulWidget {
  final String base, token;
  const FilesPage({super.key, required this.base, required this.token});
  @override
  State<FilesPage> createState() => _FilesPageState();
}

class _FilesPageState extends State<FilesPage> {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  List<dynamic> files = [];
  String status = '';
  bool busy = false;

  @override
  void initState() {
    super.initState();
    run(refresh);
  }

  Future<Uint8List> request(String route, {File? upload, String? name}) async {
    final req = await client.postUrl(Uri.parse('${widget.base}/api/files/$route'));
    req.headers.set('Authorization','Bearer ${widget.token}');
    if (upload != null) {
      req.headers.contentType = ContentType.binary;
      req.headers.set('X-File-Name', Uri.encodeComponent(name!));
      req.contentLength = await upload.length();
      await req.addStream(upload.openRead());
    }
    final res = await req.close().timeout(const Duration(seconds: 25));
    final body = BytesBuilder(copy:false);
    await for (final chunk in res.timeout(const Duration(seconds:25))) { body.add(chunk); }
    final bytes = body.takeBytes();
    if (res.statusCode >= 400) {
      String message = 'Transfer failed (${res.statusCode}).';
      try { message = jsonDecode(utf8.decode(bytes))['error'] as String; } catch (_) {}
      throw Exception(message);
    }
    return bytes;
  }

  Future<void> run(Future<void> Function() operation) async {
    if (busy) return;
    setState(() {busy=true;status='';});
    try {await operation();}
    catch (e) {if(mounted)setState(()=>status=e.toString());}
    finally {if(mounted)setState(()=>busy=false);}
  }

  Future<void> refresh() async {
    final data = jsonDecode(utf8.decode(await request('list'))) as List<dynamic>;
    if(mounted)setState(()=>files=data);
  }

  Future<void> send() async {
    final picked=await FilePicker.platform.pickFiles();
    if(picked==null || !mounted)return;
    final f=picked.files.single;
    if(f.size>5242880 || f.size==0)throw Exception('Choose a nonempty file up to 5 MB.');
    if(f.path==null)throw Exception('Choose a local file.');
    await request('send',upload:File(f.path!),name:f.name);
    if(mounted)setState(()=>status='Ready in Connected viewers on the laptop.');
  }

  Future<void> save(dynamic f) async {
    final bytes=await request('download/${f['id']}');
    if(!mounted)return;
    final path=await FilePicker.platform.saveFile(dialogTitle:'Save on phone',fileName:f['name'] as String,bytes:bytes);
    if(path==null || !mounted)return;
    await request('dismiss/${f['id']}');
    await refresh();
    if(mounted)setState(()=>status='Saved on phone.');
  }

  @override
  void dispose(){client.close(force:true);super.dispose();}

  @override
  Widget build(BuildContext context)=>ListView(padding:const EdgeInsets.all(18),children:[
    Text('Transfer a file',style:Theme.of(context).textTheme.titleLarge),
    const SizedBox(height:10),
    const Text('On the laptop, open Connected viewers and enable files for this phone.'),
    const SizedBox(height:16),
    FilledButton.icon(onPressed:busy?null:()=>run(send),icon:const Icon(Icons.upload_file),label:const Text('Send a file to laptop')),
    const Divider(height:32),
    Row(children:[const Expanded(child:Text('From laptop')),IconButton(tooltip:'Refresh',onPressed:busy?null:()=>run(refresh),icon:const Icon(Icons.refresh))]),
    if(files.isEmpty && !busy)const Text('Refresh after choosing a file on the laptop.'),
    for(final f in files)ListTile(title:Text(f['name'] as String),trailing:TextButton(onPressed:busy?null:()=>run(()=>save(f)),child:const Text('Save'))),
    if(busy)const LinearProgressIndicator(),
    if(status.isNotEmpty)Text(status),
  ]);
}
