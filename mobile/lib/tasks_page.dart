import 'dart:async';
import 'package:flutter/material.dart';

typedef TaskRequest = Future<dynamic> Function(String path,{Map<String,dynamic>? body,required bool auth});
class TasksPage extends StatefulWidget {
  final TaskRequest request;
  const TasksPage({super.key,required this.request});
  @override
  State<TasksPage> createState()=>_TasksState();
}
class _TasksState extends State<TasksPage>{
  final input=TextEditingController();
  Map<String,dynamic> task={};
  bool busy=false;
  String error='';
  Timer? timer;
  @override
  void initState(){super.initState();load();}
  Future<void> load() async {
    await act(()=>widget.request('tasks/current',auth:true));
  }
  Future<void> act(Future<dynamic> Function() request) async{
    if(busy)return;
    timer?.cancel();
    setState((){busy=true;error='';});
    try{
      final value=await request();
      if(mounted)setState(()=>task=Map<String,dynamic>.from(value as Map));
    }catch(e){if(mounted)setState(()=>error=e.toString());}
    finally{
      if(mounted){
        setState(()=>busy=false);
        if(task['state']=='Running' && error.isEmpty)timer=Timer(const Duration(seconds:2),load);
      }
    }
  }
  @override
  void dispose(){timer?.cancel();input.dispose();super.dispose();}
  @override
  Widget build(BuildContext context){
    final kind=task['kind'];
    final title=switch(kind){
      'swap'=>'Create Swap.java, compile, test and open it in VS Code',
      'python'=>'Save program.py and open it in VS Code for review',
      'java'=>'Save Main.java and open it in VS Code for review',
      'draft'=>'Save a plain-text document on the laptop',
      'download'=>'Download Python 3.13.12 (64-bit) using Chrome and verify the installer',
      _=>'',
    };
    return ListView(padding:const EdgeInsets.all(20),children:[
      TextField(controller:input,maxLength:1500,maxLines:3,decoration:const InputDecoration(labelText:'What should your laptop do?',hintText:'Write a Python palindrome program')),
      FilledButton(onPressed:busy||task['state']=='Running'?null:()=>act(()=>widget.request('tasks/plan',auth:true,body:{'prompt':input.text.trim()})),child:const Text('Preview task')),
      if(busy)const LinearProgressIndicator(),
      if(error.isNotEmpty)...[Text(error),TextButton(onPressed:busy?null:load,child:const Text('Refresh task'))],
      if(task.isNotEmpty)...[
        const SizedBox(height:20),Text(task['state'] as String,style:Theme.of(context).textTheme.titleLarge),
        Text(title),if(kind=='swap')Text("Test inputs: ${task['a']}, ${task['b']}"),
        if((task['content']??'').toString().isNotEmpty)ExpansionTile(title:const Text('Review file contents'),children:[SelectableText(task['content'] as String)]),
        if(task['state']=='Preview')FilledButton.tonal(onPressed:busy?null:()=>act(()=>widget.request('tasks/run',auth:true,body:{'id':task['id']})),child:const Text('Run on my laptop')),
        if(task['result']!=null)SelectableText(task['result'] as String),
      ]
    ]);
  }
}
