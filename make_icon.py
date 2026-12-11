from PIL import Image, ImageDraw, ImageFilter
import math
im=Image.open('icon-gemini.png').convert('RGB')
l,t,r,b=148,148,876,876
inset=22
tile=im.crop((l+inset,t+inset,r-inset,b-inset)).resize((824,824),Image.LANCZOS)
S=824*4; m=Image.new('L',(S,S),0); d=ImageDraw.Draw(m); n=5.0; pts=[]
for i in range(1440):
    a=2*math.pi*i/1440; c,s=math.cos(a),math.sin(a)
    pts.append((S/2+math.copysign(abs(c)**(2/n),c)*S/2, S/2+math.copysign(abs(s)**(2/n),s)*S/2))
d.polygon(pts,fill=255); m=m.resize((824,824),Image.LANCZOS)
out=Image.new('RGBA',(1024,1024),(0,0,0,0))
shm=Image.new('L',(1024,1024),0); shm.paste(m,(100,112)); shm=shm.filter(ImageFilter.GaussianBlur(14))
sh=Image.new('RGBA',(1024,1024),(0,0,0,255)); sh.putalpha(shm.point(lambda v:int(v*0.35))); out=Image.alpha_composite(out,sh)
t2=tile.convert('RGBA'); t2.putalpha(m); out.alpha_composite(t2,(100,100))
out.save('icon-1024.png')
