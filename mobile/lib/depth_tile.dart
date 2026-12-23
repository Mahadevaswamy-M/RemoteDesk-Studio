import 'package:flutter/material.dart';

class DepthTile extends StatefulWidget {
  const DepthTile({super.key, required this.title, required this.detail,
    required this.icon, required this.tint, required this.onTap});
  final String title, detail;
  final IconData icon;
  final Color tint;
  final VoidCallback? onTap;
  @override
  State<DepthTile> createState()=>_DepthTileState();
}

class _DepthTileState extends State<DepthTile>{
  bool pressed=false;
  @override
  Widget build(BuildContext context){
    final tint=widget.tint;
    final radius=BorderRadius.circular(18);
    final motion=MediaQuery.disableAnimationsOf(context)?Duration.zero:const Duration(milliseconds:150);
    return TweenAnimationBuilder<double>(
      duration:motion,curve:Curves.easeOutCubic,tween:Tween(end:pressed?1.0:0.0),
      builder:(context,value,child)=>Transform(alignment:Alignment.center,
        transform:Matrix4.identity()..setEntry(3,2,.0014)..rotateX(-.065*value)..rotateY(.035*value),
        child:DecoratedBox(decoration:BoxDecoration(borderRadius:radius,boxShadow:[
          BoxShadow(color:Color.lerp(const Color(0xff211e2d),tint,.28)!,offset:Offset(0,3-value)),
          BoxShadow(color:const Color(0x65080713),blurRadius:16-value*7,offset:Offset(0,8-value*4)),
        ]),child:child)),
      child:Material(borderRadius:radius,color:const Color(0xff252331),clipBehavior:Clip.antiAlias,
        child:Ink(decoration:BoxDecoration(borderRadius:radius,border:Border.all(color:Color.lerp(const Color(0xff353242),tint,.26)!),
          gradient:LinearGradient(begin:Alignment.topLeft,end:Alignment.bottomRight,colors:[
            Color.lerp(const Color(0xff252331),tint,.18)!,const Color(0xff201e2b)])),
          child:InkWell(onTap:widget.onTap,onHighlightChanged:(v)=>setState(()=>pressed=v),
            child:Padding(padding:const EdgeInsets.all(15),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              SizedBox(height:35,width:42,child:Stack(children:[
                for(final offset in [8.0,4.0,0.0])Positioned(left:offset,top:offset,child:Transform.rotate(angle:-.09,
                  child:Container(width:28,height:25,alignment:Alignment.center,decoration:BoxDecoration(
                    color:Color.lerp(const Color(0xff282534),tint,offset == 0 ? 0.34 : 0.16),borderRadius:BorderRadius.circular(6),
                    border:Border.all(color:Color.lerp(const Color(0xff413b52),tint,.48)!)),
                    child:offset==0?Icon(widget.icon,size:16,color:Colors.white):null))),
              ])),const SizedBox(height:10),
              Text(widget.title,style:const TextStyle(fontSize:16,fontWeight:FontWeight.w600)),
              Text(widget.detail,style:const TextStyle(fontSize:12,color:Color(0xffcec7db))),
            ]))))),
    );
  }
}
