import 'tasks_page.dart';
import 'files_page.dart';
import 'dart:async';
import 'brand.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

final prefs = ValueNotifier<(ThemeMode,bool,bool)>((ThemeMode.system,false,true));
late SharedPreferences storage;
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  storage = await SharedPreferences.getInstance();
  final mode = ThemeMode.values.firstWhere((v)=>v.name==storage.getString('appearance'),orElse:()=>ThemeMode.system);
  prefs.value=(mode,storage.getBool('reduceMotion')??false,storage.getBool('banners')??true);
  runApp(const RemoteDeskApp());
}
void saveOptions({ThemeMode? theme,bool? motion,bool? banners}) {
  final old=prefs.value;
  prefs.value=(theme??old.$1,motion??old.$2,banners??old.$3);
  if(theme!=null)storage.setString('appearance',theme.name);
  if(motion!=null)storage.setBool('reduceMotion',motion);
  if(banners!=null)storage.setBool('banners',banners);
}
class RemoteDeskApp extends StatelessWidget {
  const RemoteDeskApp({super.key});
  ThemeData palette(Brightness brightness){
    final dark=brightness==Brightness.dark;
    final colors=ColorScheme.fromSeed(seedColor:const Color(0xff397b73),brightness:brightness);
    return ThemeData(useMaterial3:true,colorScheme:colors,
      scaffoldBackgroundColor:dark?const Color(0xff111917):const Color(0xfff4f7f3),
      appBarTheme:AppBarTheme(backgroundColor:dark?const Color(0xff111917):const Color(0xfff4f7f3),scrolledUnderElevation:0,centerTitle:false),
      inputDecorationTheme:InputDecorationTheme(filled:true,border:OutlineInputBorder(borderRadius:BorderRadius.circular(16))),
      filledButtonTheme:FilledButtonThemeData(style:FilledButton.styleFrom(minimumSize:const Size(48,50))),
    );
  }
  @override
  Widget build(BuildContext context)=>ValueListenableBuilder(
    valueListenable:prefs,builder:(context,options,child)=>MaterialApp(
      title:'RemoteDesk',debugShowCheckedModeBanner:false,theme:palette(Brightness.light),
      darkTheme:palette(Brightness.dark),themeMode:options.$1,
      themeAnimationDuration:options.$2?Duration.zero:const Duration(milliseconds:180),
      builder:(ctx,view){final media=MediaQuery.of(ctx);return MediaQuery(data:media.copyWith(disableAnimations:media.disableAnimations||options.$2),child:view!);},
      home:const RemoteScreen(),
    ));
}
class RemoteScreen extends StatefulWidget {
  const RemoteScreen({super.key});
  @override
  State<RemoteScreen> createState() => _RemoteScreenState();
}
class _RemoteScreenState extends State<RemoteScreen> with WidgetsBindingObserver {
  final _host = TextEditingController();
  final _pair = TextEditingController();
  final _keyboardFocus = FocusNode();
  final _http = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  WebSocket? _socket;
  Timer? _meter, _ping;
  final _frame = ValueNotifier<ui.Image?>(null);
  final _fps = ValueNotifier<int>(0);
  double? _aspect;
  bool _foreground = true;
  bool get _showStream => _foreground && (_page == 0 || _fullscreen);
  String _token = '', _sessionId = '', _base = '', _message = '', _mode = 'left';
  final List<String> _notices=[];
  Map<String, dynamic> _status = {};
  List<dynamic> _sessions = [], _devices = [];
  bool _connecting = false, _decoding = false, _historyBusy = false;
  int _received = 0, _page = 4, _generation = 0;
  DateTime? _lastFrame;
  final Map<int, Offset> _touches = {};
  Offset? _start;
  DateTime? _touchAt;
  bool _multi = false, _moved = false, _dragging = false;
  double _scrollY = 0;
  Offset _padDelta = Offset.zero;
  void _flushPad() {
    final delta = _padDelta;
    _padDelta = Offset.zero;
    if (delta == Offset.zero) return;
    _action({'type':'trackMove','dx':delta.dx.clamp(-1.0,1.0),'dy':delta.dy.clamp(-1.0,1.0)});
  }
  final _viewport = TransformationController();
  bool _zooming = false;
  static const _surfaceShadow = [BoxShadow(color:Color(0x66090712),blurRadius:18,offset:Offset(0,7))];
  void _toggleZoom(){
    _cancel();
    setState(()=>_zooming=!_zooming);
  }
  int _lastMove = 0;
  bool _manual = false;
  String _tool = 'Pointer';
  String? _previousHost, _previousPair;
  bool _retryAvailable = false, _fullscreen = false;
  DateTime _lastReply = DateTime.now();

  Future<void> _scan() async {
    bool handled = false;
    final code = await Navigator.of(context).push<String>(MaterialPageRoute(
      builder: (ctx) => Scaffold(
        appBar: AppBar(title: const Text('Scan laptop pairing QR')),
        body: MobileScanner(onDetect: (capture) {
          if (handled || !ctx.mounted || ModalRoute.of(ctx)?.isCurrent != true) return;
          for (final barcode in capture.barcodes) {
            final value = barcode.rawValue;
            if (value == null) continue;
            handled = true;
            Navigator.pop(ctx, value);
            return;
          }
        }),
      ),
    ));
    if (!mounted || code == null) return;
    final match = RegExp(r'^RD3:([0-9]{1,3}(?:\.[0-9]{1,3}){3}):([0-9A-F]{16})$').firstMatch(code);
    final host = match?.group(1);
    if (match == null || host == null || host.split('.').any((p) => int.parse(p) > 255 || (p.length > 1 && p.startsWith('0')))) {
      setState(() => _message = 'Use the QR code from the laptop pairing page.');
      return;
    }
    setState(() {
      _manual = true;
      _host.text = host;
      _pair.text = match.group(2)!;
      _retryAvailable = false;
      _message = 'Scanned $host. Tap Connect over Wi-Fi to pair.';
    });
  }

  void _reconnect() {
    if (_previousHost == null || _previousPair == null || _connecting) return;
    _host.text = _previousHost!;
    _pair.text = _previousPair!;
    _connect();
  }

  void _setFullscreen(bool enabled) {
    if (_fullscreen == enabled) return;
    _cancel();
    setState(() => _fullscreen = enabled);
    SystemChrome.setPreferredOrientations(enabled
      ? [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]
      : []);
    SystemChrome.setEnabledSystemUIMode(enabled ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
  }

  bool get _controls => _sessionId.isNotEmpty && _status['controllerId'] == _sessionId && _status['online'] == true;
  @override
  void initState() {super.initState(); WidgetsBinding.instance.addObserver(this);}
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      _send({'type': 'release'});
      _touches.clear(); _dragging = false;
    }
  }
  Future<dynamic> _api(String path, {Map<String, dynamic>? body, bool auth = true}) async {
    final request = await _http.openUrl(body == null ? 'GET' : 'POST', Uri.parse('$_base/api/$path'));
    if (auth) request.headers.set('Authorization', 'Bearer $_token');
    if (body != null) {request.headers.contentType = ContentType.json; request.write(jsonEncode(body));}
    final response = await request.close().timeout(Duration(seconds:path=='tasks/plan'?55:6));
    final raw = await utf8.decoder.bind(response).join().timeout(const Duration(seconds: 6));
    final dynamic data = raw.isEmpty ? null : jsonDecode(raw);
    if (response.statusCode >= 400) throw HttpException(data is Map ? data['error'].toString() : 'Request failed');
    return data;
  }
  void _send(Map<String, dynamic> message) {
    if (_socket?.readyState == WebSocket.open) _socket!.add(jsonEncode(message));
  }
  void _action(Map<String, dynamic> action) {
    if (!_controls) return;
    if (_lastFrame == null || DateTime.now().difference(_lastFrame!).inSeconds >= 3) {
      if (mounted) setState(() => _message = 'Wait for a fresh screen.');
      return;
    }
    _send({'type': 'action', 'action': action});
  }
  String? _serverHost() {
    final input = _host.text.trim();
    final match = RegExp(r'^(?:http://)?([0-9]{1,3}(?:\.[0-9]{1,3}){3})(?::5000)?(?:/|/health/?)?$', caseSensitive: false).firstMatch(input);
    final host = match?.group(1);
    if (host == null || host.split('.').any((part) => int.parse(part) > 255 || (part.length > 1 && part.startsWith('0')))) {
      setState(() => _message = 'Enter the laptop IPv4 address or paste its HTTP address on port 5000.');
      return null;
    }
    return host;
  }

  Future<void> _checkServer() async {
    final host = _serverHost();
    if (host == null || _connecting) return;
    final url = Uri.http('$host:5000', '/health');
    setState(() { _connecting = true; _message = 'Checking $url …'; });
    final probe = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    String result;
    try {
      final request = await probe.getUrl(url);
      request.followRedirects = false;
      final response = await request.close().timeout(const Duration(seconds: 6));
      final body = await utf8.decoder.bind(response).join().timeout(const Duration(seconds: 6));
      final data = response.statusCode == 200 ? jsonDecode(body) : null;
      if (data is! Map || data['service'] != 'RemoteDesk' || data['version'] != 3) {
        result = 'This address answered, but the expected RemoteDesk v3 server was not found.';
      } else if (data['database'] != 'connected') {
        result = 'Laptop reached. Start MongoDB on the laptop, then check again.';
      } else {
        result = 'Laptop reached. MongoDB connected. Enter the current pairing token to connect.';
      }
    } on FormatException {
      result = 'This address answered with an unexpected page. Check the address in the server window.';
    } catch (error) {
      result = 'Check failed. Open $url in this phone’s browser to compare. Details: $error';
    } finally {
      probe.close(force: true);
    }
    if (mounted) setState(() { _message = result; _connecting = false; });
  }

  Future<void> _connect() async {
    if (_connecting) return;
    final host = _serverHost();
    if (host == null) return;
    setState(() {_connecting = true; _message = 'Pairing with shared backend...';});
    _base = 'http://$host:5000';
    try {
      final data = await _api('pair', auth: false, body: {'token': _pair.text.trim().toUpperCase(), 'name': 'Android app', 'client': 'android'});
      if (!mounted) return;
      _token = data['token'] as String; _sessionId = data['sessionId'] as String;
      final generation = ++_generation;
      final ws = await WebSocket.connect('ws://$host:5000/stream').timeout(const Duration(seconds: 6));
      if (!mounted || generation != _generation) {await ws.close(); return;}
      _socket = ws;
      ws.listen((dynamic event) => _onMessage(event, generation), onDone: () => _lost(generation), onError: (Object error) => _lost(generation), cancelOnError: true);
      _send({'type': 'auth', 'role': 'viewer', 'token': _token});
      _lastReply = DateTime.now();
      _ping = Timer.periodic(const Duration(seconds: 5), (_) {
        if (DateTime.now().difference(_lastReply).inSeconds >= 15) {
          _lost(generation);
          return;
        }
        _send({'type':'ping'});
        if (_foreground && (_page == 1 || _page == 2)) _loadHistory();
      });
      _meter = Timer.periodic(const Duration(seconds: 1), (_) {if (mounted) {_fps.value = _received; _received = 0;}});
      setState(() {_page = 4; _message = 'Connected. Tap Take control to use mouse and keyboard.';});
      _loadHistory();
    } catch (error) {
      try {if (_token.isNotEmpty) await _api('disconnect', body: {});} catch (_) {}
      _clear();
      if (mounted) setState(() => _message = 'Connection failed: $error');
    } finally {if (mounted) setState(() => _connecting = false);}
  }
  Future<void> _onMessage(dynamic event, int generation) async {
    if (!mounted || generation != _generation) return;
    _lastReply = DateTime.now();
    if (event is String) {
      final m = jsonDecode(event) as Map<String, dynamic>;
      if (m['type'] == 'ready') {
        _previousHost = Uri.parse(_base).host;
        _previousPair = _pair.text.trim().toUpperCase();
        _retryAvailable = false;
      }
      if (m['type'] == 'status' || m['type'] == 'ready') {
        const visibleKeys = ['controllerId', 'controllerName', 'database', 'device', 'online', 'profile', 'qualityMode','battery','plugged'];
        if (visibleKeys.any((key) => m[key] != _status[key])) {
          setState(() => _status = m);
        }
      }
      if (m['type']=='notice') {
        final line="${m['app']} · ${m['text']}";
        setState(() {_notices.insert(0,line);if(_notices.length>30)_notices.removeLast();});
        if(_foreground && prefs.value.$3)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(line),duration:const Duration(seconds:3)));
      }
      if (m['type'] == 'error' || m['type'] == 'result') setState(() => _message = m['message'].toString());
      if (m['type'] == 'ended') {
        final expired = m['reason'] == 'session expired';
        _retryAvailable = expired && _previousHost != null;
        if (!expired) _forgetPair();
        _clear(); if (mounted) setState(() => _message = m['reason'].toString());
      }
      return;
    }
    if (!_showStream || _decoding) {_send({'type':'ack'}); return;}
    _decoding = true;
    try {
      final codec = await ui.instantiateImageCodec(event is Uint8List ? event : Uint8List.fromList(event as List<int>));
      late ui.Image next;
      try {next = (await codec.getNextFrame()).image;} finally {codec.dispose();}
      if (!mounted || generation != _generation || !_showStream) {next.dispose(); return;}
      final previous = _frame.value;
      final aspect = next.width / next.height;
      if (_aspect != aspect) setState(() => _aspect = aspect);
      _lastFrame = DateTime.now();
      _received++;
      _frame.value = next;
      WidgetsBinding.instance.addPostFrameCallback((_) => previous?.dispose());
    } catch (_) {if (mounted) setState(() => _message = 'A stream frame could not be decoded.');}
    finally {_decoding = false; if (generation == _generation) _send({'type':'ack'});}
  }
  void _lost(int generation) {
    if (!mounted || generation != _generation) return;
    _retryAvailable = _previousHost != null;
    _clear(); setState(() => _message = 'Connection lost. When Wi-Fi returns, tap Reconnect.');
  }
  void _forgetPair() {
    _previousHost = null; _previousPair = null; _retryAvailable = false; _pair.clear();
  }
  void _clear() {
    _zooming=false; _viewport.value=Matrix4.identity();
    if (_fullscreen && mounted) _setFullscreen(false);
    _generation++; _ping?.cancel(); _meter?.cancel(); _socket?.close(); _socket = null;
    final old = _frame.value; _frame.value = null; _aspect = null; _lastFrame = null; _token = ''; _sessionId = ''; _status = {};
    _page=4; _notices.clear(); _sessions = []; _devices = []; _touches.clear(); _dragging = false; _received = 0; _fps.value = 0;
    WidgetsBinding.instance.addPostFrameCallback((_) => old?.dispose());
  }
  Future<void> _disconnect() async {
    _forgetPair();
    _send({'type':'release'});
    try {await _api('disconnect', body: {});} catch (_) {}
    _clear(); if (mounted) setState(() => _message = 'Disconnected.');
  }
  void _selectPage(int page) {
    if (page == _page) return;
    if (_touches.isNotEmpty) _cancel();
    setState(() => _page = page);
    if (page == 1 || page == 2) _loadHistory();
  }
  Future<void> _loadHistory() async {
    if (_historyBusy || _token.isEmpty) return;
    _historyBusy = true; final generation = _generation;
    try {
      final results = await Future.wait([_api('sessions'), _api('devices')]);
      if (mounted && generation == _generation) setState(() {_sessions = results[0] as List<dynamic>; _devices = results[1] as List<dynamic>;});
    } catch (e) {if (mounted && generation == _generation) setState(() => _message = 'History: $e');}
    finally {_historyBusy = false;}
  }
  Map<String,dynamic> _point(Offset p, Size size) => {'x':(p.dx/size.width).clamp(0.0,1.0),'y':(p.dy/size.height).clamp(0.0,1.0)};
  void _down(PointerDownEvent e, Size size) {
    if (!_controls) return;
    _keyboardFocus.requestFocus(); _touches[e.pointer] = e.localPosition;
    if (_touches.length == 1) {
      _start = e.localPosition; _touchAt = DateTime.now(); _multi = false; _moved = false;
      _padDelta = Offset.zero;
      _dragging = _mode == 'drag' || _mode == 'highlight';
      if (_dragging) _action({'type':'down','button':'left',..._point(e.localPosition,size)});
    } else {
      _padDelta = Offset.zero; _multi = true; _dragging = false; _action({'type':'release'});
      _scrollY = _touches.values.fold<double>(0,(s,p)=>s+p.dy)/_touches.length;
    }
  }
  void _move(PointerMoveEvent e, Size size) {
    if (!_touches.containsKey(e.pointer)) return;
    final previous = _touches[e.pointer]!;
    _touches[e.pointer] = e.localPosition;
    if (_start != null && (e.localPosition-_start!).distance > 8) _moved = true;
    if (_touches.length >= 2) {
      final y = _touches.values.fold<double>(0,(s,p)=>s+p.dy)/_touches.length;
      if ((y-_scrollY).abs() > 12) {_action({'type':'scroll','amount':y>_scrollY?2:-2});_scrollY=y;}
    } else if (_mode == 'trackpad' && !_multi && _moved) {
      final delta = e.localPosition - previous;
      _padDelta += Offset(delta.dx / size.width, delta.dy / size.height);
      final now = DateTime.now().millisecondsSinceEpoch;
      if (now - _lastMove >= 32) {
        _flushPad();
        _lastMove = now;
      }
    } else if (_dragging && DateTime.now().millisecondsSinceEpoch-_lastMove>40) {
      _lastMove=DateTime.now().millisecondsSinceEpoch;
      _action({'type':'move',..._point(e.localPosition,size)});
    }
  }
  void _up(PointerUpEvent e, Size size) {
    if (!_touches.containsKey(e.pointer)) return;
    if (_mode == 'trackpad' && !_multi) _flushPad();
    if (_dragging) _action({'type':'up','button':'left',..._point(e.localPosition,size)});
    else if (!_multi && !_moved && _touchAt != null) {
      final button = DateTime.now().difference(_touchAt!).inMilliseconds>550?'right':_mode;
      if (_mode == 'trackpad') {
        _action({'type':'trackClick','button':button=='right'?'right':'left'});
      } else {
        _action({'type':'click','button':button,..._point(e.localPosition,size)});
      }
    }
    _touches.remove(e.pointer);
    if (_touches.isEmpty) {_start=null;_touchAt=null;_dragging=false;}
  }
  void _cancel() {_action({'type':'release'});_touches.clear();_dragging=false;}
  void _physicalKey(KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return;
    if (HardwareKeyboard.instance.isControlPressed || HardwareKeyboard.instance.isAltPressed || HardwareKeyboard.instance.isMetaPressed) return;
    final keys = {LogicalKeyboardKey.enter:'enter',LogicalKeyboardKey.backspace:'backspace',LogicalKeyboardKey.tab:'tab',LogicalKeyboardKey.escape:'esc',LogicalKeyboardKey.arrowUp:'up',LogicalKeyboardKey.arrowDown:'down',LogicalKeyboardKey.arrowLeft:'left',LogicalKeyboardKey.arrowRight:'right',LogicalKeyboardKey.delete:'delete'};
    final key = keys[event.logicalKey];
    if (key != null) {_action({'type':'key','key':key}); return;}
    final char = event.character;
    if (char != null && char.length==1 && char.codeUnitAt(0)>=32 && char.codeUnitAt(0)<=126) _action({'type':'text','text':char});
  }
  Future<void> _typeText() async {
    String draft='';
    final text=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Type on laptop'),
      content:TextField(autofocus:true,maxLength:200,maxLines:1,autocorrect:false,enableSuggestions:false,
        decoration:const InputDecoration(hintText:'Hello from RemoteDesk',helperText:'Click in laptop Notepad first.'),onChanged:(v)=>draft=v),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,draft),child:const Text('Send'))],
    ));
    if (!mounted || text==null || text.isEmpty) return;
    if (text.length>200 || text.codeUnits.any((c)=>c<32||c>126)) {setState(()=>_message='Use English letters, numbers and basic symbols.');return;}
    _action({'type':'text','text':text});
  }
  String _date(dynamic value) => value==null?'No recorded end':DateTime.tryParse(value.toString())?.toLocal().toString().split('.').first??value.toString();
  @override
  void dispose() {
    if (_fullscreen) {
      SystemChrome.setPreferredOrientations([]);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    WidgetsBinding.instance.removeObserver(this);_send({'type':'release'});_ping?.cancel();_meter?.cancel();_socket?.close();_http.close(force:true);
    _viewport.dispose();_frame.value?.dispose();_frame.dispose();_fps.dispose();_host.dispose();_pair.dispose();_keyboardFocus.dispose();super.dispose();
  }
  @override
  Widget build(BuildContext context) {
    if (_fullscreen) {
      return PopScope(canPop: false, onPopInvokedWithResult: (popped, _) {
        if (!popped) _setFullscreen(false);
      }, child: Scaffold(backgroundColor: Colors.black, body: Stack(children: [
        Positioned.fill(child: _screen()),
        Positioned(top: 4, right: 8, child: SafeArea(child: Material(
          color: Colors.black87, borderRadius: BorderRadius.circular(12),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(tooltip: _zooming?'Use control mode':'Pinch to zoom',onPressed:_toggleZoom,icon:Icon(_zooming?Icons.touch_app:Icons.zoom_in)),
            IconButton(tooltip: 'Keyboard', onPressed: _controls ? _typeText : null, icon: const Icon(Icons.keyboard)),
            IconButton(tooltip: 'Exit landscape', onPressed: () => _setFullscreen(false), icon: const Icon(Icons.fullscreen_exit)),
          ]),
        ))),
      ])));
    }
    return PopScope(canPop:_page==4,onPopInvokedWithResult:(popped,_){
      if(!popped && _page!=4)_selectPage(4);
    },child:Scaffold(drawer:_drawer(),appBar:AppBar(title:Text(_page==4?'RemoteDesk':pages[_page]),actions:[
      if(_token.isNotEmpty && _page==0)IconButton(tooltip:'Full screen',onPressed:()=>_setFullscreen(true),icon:const Icon(Icons.fullscreen)),
      if(_token.isNotEmpty && _page!=6)IconButton(tooltip:'Notifications',onPressed:()=>_selectPage(6),icon:const Icon(Icons.notifications_none)),
    ]),
      bottomNavigationBar:_token.isEmpty || ![4,0,3].contains(_page)?null:NavigationBar(
        selectedIndex:[4,0,3].indexOf(_page),onDestinationSelected:(i)=>_selectPage([4,0,3][i]),
        animationDuration:_motion(context),destinations:[for(final id in [4,0,3])NavigationDestination(icon:Icon(icons[id]),label:pages[id])]),
      body:SafeArea(child:TweenAnimationBuilder<double>(key:ValueKey((_token.isEmpty?'pair':'session')+_page.toString()),
        tween:Tween(begin:0.0,end:1.0),duration:_motion(context),curve:Curves.easeOutCubic,
        builder:(context,value,child)=>Transform.translate(offset:Offset(0,(1-value)*8),child:Opacity(opacity:value,child:child)),
        child:_page==5?ValueListenableBuilder(valueListenable:prefs,builder:(ctx,options,_)=>_settings()):_token.isEmpty?SingleChildScrollView(padding:const EdgeInsets.all(24),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        _hero('Connect your laptop','Scan the QR code on the RemoteDesk host website.',Icons.laptop_mac,
          action:FilledButton.tonalIcon(onPressed:_connecting?null:_scan,icon:const Icon(Icons.qr_code_scanner),label:const Text('Scan QR code'))),
        const SizedBox(height:16),OutlinedButton.icon(onPressed:_connecting?null:()=>setState(()=>_manual=!_manual),icon:const Icon(Icons.keyboard),label:Text(_manual?'Hide manual pairing':'Enter address and token')),
        const SizedBox(height:12),
        if (_retryAvailable) FilledButton.icon(onPressed: _connecting ? null : _reconnect,
          icon: const Icon(Icons.refresh), label: Text('Reconnect to $_previousHost')),
        AnimatedSize(duration:_motion(context),curve:Curves.easeOutCubic,child:!_manual?const SizedBox.shrink():Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          const SizedBox(height:8),
          TextField(controller:_host,enabled:!_connecting,keyboardType:TextInputType.url,autocorrect:false,decoration:const InputDecoration(labelText:'Laptop IP or server URL')),
          const SizedBox(height:12),TextField(controller:_pair,enabled:!_connecting,obscureText:true,autocorrect:false,enableSuggestions:false,decoration:const InputDecoration(labelText:'Pairing token')),
          const SizedBox(height:16),FilledButton(onPressed:_connecting?null:_connect,child:const Text('Connect over Wi-Fi')),
          TextButton(onPressed:_connecting?null:_checkServer,child:const Text('Check connection')),
        ])),
        const SizedBox(height:16),Text(_message),const SizedBox(height:24),const Text('Trusted local network only. HTTP/WebSocket traffic is not encrypted. No internet relay.',style:TextStyle(fontSize:12)),
      ])):_page==4?_home():_page==6?_inbox():_page==7?TasksPage(request:_api):_page==3?FilesPage(base:_base,token:_token):_page==1?RefreshIndicator(onRefresh:_loadHistory,child:ListView(physics:const AlwaysScrollableScrollPhysics(),padding:const EdgeInsets.all(16),children:[
        Text(_status['database']?.toString()??'MongoDB'),if(_sessions.isEmpty)const ListTile(title:Text('No sessions to show')),
        for(final dynamic s in _sessions)Card(child:ListTile(title:Text('${s['name']} • ${s['client']}'),subtitle:Text('${s['device']}\nStarted: ${_date(s['startedAt'])}\nEnded: ${_date(s['endedAt'])}'))),
      ])):_page==2?RefreshIndicator(onRefresh:_loadHistory,child:ListView(physics:const AlwaysScrollableScrollPhysics(),padding:const EdgeInsets.all(16),children:[
        if(_devices.isEmpty)const ListTile(title:Text('No devices to show')),for(final dynamic d in _devices)Card(child:ListTile(leading:const Icon(Icons.computer),title:Text(d['name'].toString()),subtitle:Text('${d['mode']} • ${d['profile']}\nLast seen: ${_date(d['lastSeen'])}'))),
      ])):LayoutBuilder(builder:(context,box)=>SingleChildScrollView(child:Column(children:[
        Padding(padding:const EdgeInsets.symmetric(vertical:12,horizontal:16),child:ValueListenableBuilder<int>(valueListenable:_fps,builder:(context,fps,_)=>Text('${_status['device']??'Laptop'} · $fps FPS'))),
        Container(margin:const EdgeInsets.symmetric(horizontal:12),height:box.maxHeight*.48,
          decoration:BoxDecoration(color:Colors.black,borderRadius:BorderRadius.circular(16),boxShadow:_surfaceShadow),
          clipBehavior:Clip.antiAlias,child:_screen()),
        Padding(padding:const EdgeInsets.fromLTRB(16,14,16,0),child:FilledButton.icon(
          onPressed:()=>_send({'type':_controls?'release':'claim'}),icon:const Icon(Icons.touch_app_outlined),
          label:Text(_controls?'Release control':'Take control'))),
        ExpansionTile(title:const Text('Display options'),childrenPadding:const EdgeInsets.fromLTRB(16,0,16,12),children:[
          DropdownButton<String>(value:(_status['qualityMode']??_status['profile']??'balanced') as String,onChanged:_controls?(v){if(v!=null)_send({'type':'profile','value':v});}:null,items:const [DropdownMenuItem(value:'auto',child:Text('Auto quality')),DropdownMenuItem(value:'economy',child:Text('Economy 8 FPS')),DropdownMenuItem(value:'balanced',child:Text('Balanced 12 FPS')),DropdownMenuItem(value:'smooth',child:Text('Smooth 20 FPS'))]),
          Wrap(spacing:12,alignment:WrapAlignment.center,children:[
            FilterChip(label:const Text('Zoom'),selected:_zooming,onSelected:(_)=>_toggleZoom()),
            TextButton(onPressed:()=>_viewport.value=Matrix4.identity(),child:const Text('Fit screen'))]),
          if(_zooming)const Text('Pinch to zoom and drag to pan.'),
        ]),
        Container(margin:const EdgeInsets.all(12),padding:const EdgeInsets.all(16),decoration:BoxDecoration(boxShadow:_surfaceShadow,color:Theme.of(context).colorScheme.surfaceContainer,borderRadius:BorderRadius.circular(20)),
          child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            SegmentedButton<String>(showSelectedIcon:false,segments:const [
              ButtonSegment(value:'Pointer',label:Text('Pointer')),ButtonSegment(value:'Scroll',label:Text('Scroll')),ButtonSegment(value:'Keys',label:Text('Keys'))],
              selected:{_tool},onSelectionChanged:(v)=>setState(()=>_tool=v.first)),
            const SizedBox(height:12),
            AnimatedSize(duration:_motion(context),curve:Curves.easeOutCubic,child:AnimatedSwitcher(duration:_motion(context),
              child:Column(key:ValueKey(_tool),crossAxisAlignment:CrossAxisAlignment.stretch,children:[
                if(_tool=='Pointer') DropdownButtonFormField<String>(
                  initialValue:_mode,decoration:const InputDecoration(labelText:'Pointer mode'),
                  items:[for(final mode in ['left','right','double','drag','trackpad','highlight'])
                    DropdownMenuItem(value:mode,child:Text({'left':'Left click','right':'Right click','double':'Double click','drag':'Drag','trackpad':'Trackpad','highlight':'Highlight'}[mode]!))],
                  onChanged:(mode){if(mode==null)return;if(_touches.isNotEmpty)_cancel();setState((){_mode=mode;_zooming=false;});}),
                if(_tool=='Pointer' && _mode=='trackpad')
                  const Text('Swipe on the preview to move the cursor. Lift and swipe again to keep moving. Tap to click. Use two fingers to scroll.'),
                if(_tool=='Pointer' && _mode=='highlight') ...[
                  const Text('In the PowerPoint slide show, select the pen icon and choose Highlighter. Trace on the preview to mark the slide.'),
                  _buttonGrid([for(final step in ['Previous slide','Next slide'])
                    OutlinedButton(onPressed:_controls?()=>_action({'type':'key','key':step=='Next slide'?'pagedown':'pageup'}):null,child:Text(step))]),
                ],
                if(_tool=='Scroll') _buttonGrid([for(final delta in [3,-3])
                  OutlinedButton(onPressed:_controls?()=>_action({'type':'scroll','amount':delta}):null,child:Text(delta>0?'Scroll up':'Scroll down'))]),
                if(_tool=='Keys') ...[
                  FilledButton.icon(onPressed:_controls?_typeText:null,icon:const Icon(Icons.keyboard),label:const Text('Type text')),
                  ExpansionTile(title:const Text('Special keys'),children:[_buttonGrid([for(final k in ['enter','backspace','tab','esc','up','down','left','right'])
                    OutlinedButton(onPressed:_controls?()=>_action({'type':'key','key':k}):null,child:Text(k))])]),
                ],
              ]))),
          ])),
        Padding(padding:const EdgeInsets.all(8),child:Text('Controller: ${_status['controllerName']??'None'}\n$_message',textAlign:TextAlign.center)),
        const SizedBox(height:16),
      ]))))),
    ));
  }
  static const pages = ['Desktop','Sessions','Devices','Files','Home','Settings','Notifications','AI Tasks'];
  static const icons = [Icons.desktop_windows_outlined, Icons.history, Icons.devices_outlined,
    Icons.folder_outlined, Icons.home_outlined, Icons.tune_rounded, Icons.notifications_none, Icons.auto_awesome];
  Widget _drawer() => Drawer(child:SafeArea(child:ListView(padding:const EdgeInsets.all(16),children:[
    Padding(padding:const EdgeInsets.fromLTRB(12,16,12,24),child:Row(children:[
      ClipRRect(borderRadius:BorderRadius.circular(10),child:Image.memory(remoteDeskMark,width:40,height:40)),
      const SizedBox(width:12),Text('RemoteDesk',style:Theme.of(context).textTheme.titleLarge)])),
    for(final id in [4,7,0,3,6,1,2,5]) ListTile(leading:Icon(icons[id]),title:Text(pages[id]),selected:_page==id,
      shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14)),enabled:_token.isNotEmpty||id==4||id==5,
      onTap:(){Navigator.pop(context);_selectPage(id);}),
    if(_token.isNotEmpty)...[const Divider(),ListTile(leading:const Icon(Icons.link_off),title:const Text('Disconnect'),onTap:(){Navigator.pop(context);_disconnect();})]
  ])));
  Widget _hero(String title,String detail,IconData icon,{Widget? action}){
    return Container(padding:const EdgeInsets.all(24),decoration:BoxDecoration(
      borderRadius:BorderRadius.circular(26),gradient:const LinearGradient(begin:Alignment.topLeft,end:Alignment.bottomRight,
        colors:[Color(0xff163c39),Color(0xff275c51),Color(0xff345148)]),
      boxShadow:const [BoxShadow(color:Color(0x2420473c),blurRadius:18,offset:Offset(0,7))]),
      child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Icon(icon,color:const Color(0xffb9ead1),size:30),const SizedBox(height:20),
        Text(title,style:const TextStyle(color:Colors.white,fontSize:26,fontWeight:FontWeight.w600)),
        const SizedBox(height:6),Text(detail,style:const TextStyle(color:Color(0xffdeeee3),height:1.4)),
        if(action!=null)...[const SizedBox(height:16),action]
      ]));
  }
  Widget _home()=>ListView(padding:const EdgeInsets.all(20),children:[
    _hero(_status['device']?.toString()??'Connected laptop',
      _status['battery']==null?'Connected over your local network':'Laptop battery ${_status['battery']}%${_status['plugged']==true?' · Plugged in':''}',
      Icons.laptop_mac,action:FilledButton.tonalIcon(onPressed:()=>_selectPage(0),icon:const Icon(Icons.open_in_full),label:const Text('Open desktop'))),
    const SizedBox(height:20),
    for(final item in [(7,'Give your laptop a task'),(3,'Send or collect a file'),(6,'Laptop alerts from this session'),(1,'Recent connections')])
      Card(elevation:0,child:ListTile(contentPadding:const EdgeInsets.symmetric(horizontal:18,vertical:7),leading:Icon(icons[item.$1]),
        title:Text(pages[item.$1]),subtitle:Text(item.$2),trailing:const Icon(Icons.chevron_right),onTap:()=>_selectPage(item.$1))),
  ]);
  Widget _settings()=>ListView(padding:const EdgeInsets.all(20),children:[
    Text('Appearance',style:Theme.of(context).textTheme.titleLarge),
    const SizedBox(height:12),Wrap(spacing:8,runSpacing:6,children:[for(final mode in ThemeMode.values)
      ChoiceChip(label:Text({'system':'System','light':'Light','dark':'Dark'}[mode.name]!),selected:prefs.value.$1==mode,
        onSelected:(_)=>saveOptions(theme:mode))]),
    const SizedBox(height:20),
    SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Reduce motion'),subtitle:const Text('Keep page transitions still.'),value:prefs.value.$2,onChanged:(v)=>saveOptions(motion:v)),
    const Divider(height:32),
    SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('In-app alert banners'),subtitle:const Text('Alerts are also kept in Notifications for this session.'),value:prefs.value.$3,onChanged:(v)=>saveOptions(banners:v)),
  ]);
  Widget _inbox()=>ListView(padding:const EdgeInsets.all(20),children:[
    if(_notices.isEmpty)_hero('No notifications yet','New laptop alerts will appear here while connected.',Icons.notifications_none)
    else for(final line in _notices) Card(elevation:0,child:ListTile(leading:const Icon(Icons.notifications_outlined),title:Text(line))),
  ]);
  Duration _motion(BuildContext context) => MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds:180);
  Widget _buttonGrid(List<Widget> buttons) => LayoutBuilder(builder:(context,box)=>Wrap(spacing:8,runSpacing:8,
    children:[for(final button in buttons) SizedBox(width:(box.maxWidth-8)/2,child:button)]));
  Widget _screen() => Center(child:_aspect==null?const Text('Waiting for live stream…',style:TextStyle(color:Colors.white)):AspectRatio(aspectRatio:_aspect!,child:IgnorePointer(ignoring:!_controls && !_zooming,child:InteractiveViewer(transformationController:_viewport,minScale:1,maxScale:4,panEnabled:_zooming,scaleEnabled:_zooming,child:IgnorePointer(ignoring:_zooming,child:LayoutBuilder(builder:(context,c)=>KeyboardListener(focusNode:_keyboardFocus,onKeyEvent:_physicalKey,child:Listener(
    behavior:HitTestBehavior.opaque,onPointerDown:(e)=>_down(e,c.biggest),onPointerMove:(e)=>_move(e,c.biggest),onPointerUp:(e)=>_up(e,c.biggest),onPointerCancel:(_)=>_cancel(),
    child:GestureDetector(onScaleStart:(_){},onScaleUpdate:(_){},onScaleEnd:(_){},child:RepaintBoundary(
      child:ValueListenableBuilder<ui.Image?>(
        valueListenable:_frame,
        builder:(context,image,_)=>RawImage(image:image,fit:BoxFit.fill,filterQuality:FilterQuality.low),
      ),
    )),
  ))))))));
}
