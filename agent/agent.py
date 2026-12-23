"""Owner-approved primary-screen capture and input. No unattended mode."""
import io
import json
import socket
import threading
import time
from collections import deque
from pathlib import Path

from power import read_power

import mss
import pyautogui as pg
import websocket
from PIL import Image, ImageDraw

pg.FAILSAFE = True
pg.PAUSE = 0


def main():
    print('RemoteDesk Unified v3 — continuous screen stream')
    print('VIEW shares the primary screen. CONTROL also permits mouse and keyboard.')
    mode = input('Approve by typing VIEW or CONTROL: ').strip().upper()
    if mode not in ('VIEW', 'CONTROL'):
        return
    print('Ctrl+C or moving the cursor to a screen corner stops access.')
    runtime = json.loads((Path(__file__).resolve().parent.parent / 'server' / '.runtime.json').read_text())
    ws = websocket.create_connection(f"ws://127.0.0.1:{runtime['port']}/stream", timeout=5, http_no_proxy=['127.0.0.1'])
    ws.send(json.dumps({'type':'auth','role':'agent','key':runtime['agentKey'],'mode':mode,'device':socket.gethostname()}))
    ws.settimeout(2)
    stop = threading.Event()
    frame_ready = threading.Event()
    frame_ready.set()
    commands = deque()
    lock = threading.Lock()
    send_lock = threading.Lock()
    settings = {'width':1024,'fps':12,'quality':60,'viewers':0}
    held = False
    held_at = 0
    text_pending = deque()
    last_session = None

    def send(message):
        with send_lock:
            ws.send(json.dumps(message))

    def release_mouse():
        # Always release on exit, even if a fail-safe corner caused the exit.
        # PyAutoGUI uses the native input API on both Windows and macOS.
        pg.mouseUp(button='left')

    def receiver():
        try:
            while not stop.is_set():
                try:
                    raw = ws.recv()
                except websocket.WebSocketTimeoutException:
                    continue
                if not raw:
                    break
                msg = json.loads(raw)
                if msg['type'] == 'frameAck':
                    frame_ready.set()
                elif msg['type'] in ('ready','profile'):
                    with lock:
                        for key in ('width','fps','quality','viewers'):
                            if key in msg:
                                settings[key] = msg[key]
                elif msg['type'] == 'viewers':
                    with lock:
                        settings['viewers'] = msg['count']
                elif msg['type'] == 'reset':
                    with lock:
                        commands.clear()
                        commands.append({'action':{'type':'release'},'expiresAt':time.time()*1000+2000})
                elif msg['type'] == 'action':
                    with lock:
                        # Replace only adjacent moves; preserve down/up ordering.
                        if commands and msg['action']['type']=='move' and commands[-1]['action']['type']=='move':
                            commands[-1]=msg
                        elif len(commands)<100:
                            commands.append(msg)
                elif msg['type']=='error':
                    print(msg.get('message','Agent error'))
        except Exception as error:
            if not stop.is_set():
                print('Connection ended:',error)
        finally:
            stop.set()

    thread=threading.Thread(target=receiver,daemon=True)
    thread.start()
    last_capture=last_heartbeat=0
    try:
        with mss.mss() as capture:
            while not stop.is_set():
                pg.failSafeCheck()
                now=time.monotonic()
                if now-last_heartbeat>=1:
                    percent, plugged = read_power()
                    send({'type':'heartbeat','battery':percent,'plugged':plugged})
                    last_heartbeat=now
                with lock:
                    batch=[commands.popleft() for _ in range(min(20,len(commands)))]
                    conf=dict(settings)
                for item in batch:
                    if item.get('expiresAt',0)<time.time()*1000:
                        continue
                    a=item['action']; kind=a.get('type')
                    if kind=='release':
                        release_mouse();held=False;text_pending.clear();last_session=None;continue
                    if mode!='CONTROL':
                        continue
                    width,height=pg.size()
                    if kind in ('move','down','up','click'):
                        x,y=a.get('x'),a.get('y')
                        if not (isinstance(x,(int,float)) and isinstance(y,(int,float)) and 0<=x<=1 and 0<=y<=1):
                            continue
                        px,py=max(1,min(width-2,int(x*width))),max(1,min(height-2,int(y*height)))
                        if kind=='move':
                            pg.moveTo(px,py)
                            if held:held_at=now
                        elif kind=='down':
                            pg.moveTo(px,py);pg.mouseDown(button='left');held=True;held_at=now
                        elif kind=='up':
                            pg.moveTo(px,py);release_mouse();held=False
                        else:
                            b=a.get('button')
                            if b in ('left','right','double'):
                                pg.click(px,py,button='right' if b=='right' else 'left',clicks=2 if b=='double' else 1,interval=.08)
                    elif kind=='trackMove':
                        dx,dy=a.get('dx'),a.get('dy')
                        if all(isinstance(v,(float,int)) and abs(v)<=1 for v in (dx,dy)):
                            cx,cy=pg.position()
                            pg.moveTo(max(1,min(width-2,round(cx+dx*width))),
                                      max(1,min(height-2,round(cy+dy*height))))
                    elif kind=='trackClick' and a.get('button') in ('left','right'):
                        pg.click(button=a['button'])
                    elif kind=='scroll' and isinstance(a.get('amount'),int) and 0<abs(a['amount'])<=5:
                        pg.scroll(a['amount'])
                    elif kind=='key' and a.get('key') in ('enter','backspace','tab','esc','up','down','left','right','delete','home','end','pageup','pagedown','space'):
                        pg.press(a['key'])
                    elif kind=='text':
                        text=a.get('text','')
                        if isinstance(text,str) and 1<=len(text)<=200 and all(32<=ord(c)<=126 for c in text):
                            if len(text_pending)+len(text)<=400:
                                text_pending.extend(text);last_session=item.get('sessionId')
                    if kind not in ('move','trackMove','text'):
                        send({'type':'result','sessionId':item.get('sessionId'),'ok':True,'message':'Input executed'})
                # Type incrementally so capture and fail-safe checks remain responsive.
                for _ in range(min(3,len(text_pending))):
                    pg.write(text_pending.popleft(),_pause=False)
                if not text_pending and last_session:
                    send({'type':'result','sessionId':last_session,'ok':True,'message':'Text typed'})
                    last_session=None
                if held and now-held_at>1.5:
                    release_mouse();held=False
                if conf['viewers'] and frame_ready.is_set() and now-last_capture>=1/conf['fps']:
                    width,height=pg.size()
                    shot=capture.grab({'left':0,'top':0,'width':width,'height':height})
                    image=Image.frombytes('RGB',shot.size,shot.bgra,'raw','BGRX')
                    # MSS doesn't capture the cursor; add a small cursor marker.
                    cx,cy=pg.position()
                    draw=ImageDraw.Draw(image)
                    draw.ellipse((cx-5,cy-5,cx+5,cy+5),fill='#64e5c4',outline='black',width=2)
                    image.thumbnail((conf['width'],round(conf['width']*height/width)))
                    data=io.BytesIO();image.save(data,format='JPEG',quality=conf['quality'])
                    frame_ready.clear()
                    with send_lock:
                        ws.send_binary(data.getvalue())
                    last_capture=now
                time.sleep(.005)
    except (KeyboardInterrupt,pg.FailSafeException):
        print('\nOwner stopped sharing and control.')
    except Exception as error:
        print('\nAgent stopped:',error)
    finally:
        stop.set()
        release_mouse()
        ws.close()
        thread.join(timeout=2)


if __name__=='__main__':
    try:
        main()
    except Exception as error:
        print('Could not start agent:',error)
        print('Start the matching server first, then restart this agent.')
