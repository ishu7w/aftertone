// Everything behind the page: the paper landscape, the liquid glass and the record. One WebGL canvas, three programs.
{
const { canvas, mix, clamp } = AT;
const HEAD = `#version 300 es
precision highp float; out vec4 frag; uniform vec2 R,ptr; uniform float T,alpha,kick;
#define sat(x) clamp(x,0.,1.)
float hash(vec2 p){ vec3 q=fract(vec3(p.xyx)*.1031); q+=dot(q,q.yzx+33.33); return fract((q.x+q.y)*q.z); }
float noise(vec2 p){ vec2 i=floor(p),f=fract(p); f=f*f*(3.-2.*f); return mix(mix(hash(i),hash(i+vec2(1,0)),f.x),mix(hash(i+vec2(0,1)),hash(i+vec2(1,1)),f.x),f.y); }
void done(vec3 c){ c+=(hash(gl_FragCoord.xy+fract(T)*61.)-.5)/170.; frag=vec4(sat(c)*alpha,alpha); }
`;
// ---- the landscape. Six sheets of paper at different distances, so moving the camera is only a change of scale per sheet
const LAND = HEAD + `uniform float fly,lift,rise,dark,stars,vx,win,cab,sunR,moon; uniform vec2 sun; uniform vec3 P[13]; uniform sampler2D ridge,letters; uniform vec4 gd[9],gs[9]; uniform float ga; uniform vec3 ink,inkSun;
uniform vec4 glow,gstyle; uniform vec2 gang; uniform vec3 g0,g1; uniform float notch;
const float Z[6]=float[6](9.,6.6,4.8,3.3,2.2,1.45);
float top(float u,int i){ return texture(ridge,vec2((u+1.5)*.25,(float(i)+.5)/12.)).r+.7; } float calmTop(float u,int i){ return texture(ridge,vec2((u+1.5)*.25,(float(i)+6.5)/12.)).r+.7; } // the outline, and the same outline without its small stones
// fir trees along a ridge: how much of this point they cover
float firs(vec2 q,int i,float n,float size,float px){ float c=0.; for(int k=-1;k<2;k++){ float id=floor(q.x*n)+float(k), r=hash(vec2(id,float(i)*7.+3.)), keep=step(.42,noise(vec2(id*.13,float(i)*5.))); float cu=(id+.5+(r-.5)*.7)/n, h=size*(.55+.75*r)*keep; if(h<=0.) continue; float t=(top(cu,i)+.003-q.y)/h; if(t<-.1||t>1.) continue;
  float w=h*.24*(1.-t)*(.62+.38*fract(-t*6.+r)); c=max(c,smoothstep(-px,px,w-abs(q.x-cu))*step(0.,t)+step(t,0.)*step(abs(q.x-cu),h*.02)); } return c; }
float edge(float d){ return exp(-2.9*d)*(1.-d*d)*step(d,1.); }
void main(){ float asp=R.x/R.y, y=1.-gl_FragCoord.y/R.y, x=gl_FragCoord.x/R.y, cam=fly*6.15; const float HC=.42;
  // sky
  float sy=y-lift*.10+ptr.y*.004; vec3 col=mix(P[0],P[1],smoothstep(-.05,.26,sy)); col=mix(col,P[2],smoothstep(.20,.50,sy)); col=mix(col,P[3],smoothstep(.44,.64,sy));
  if(stars>.003){ vec2 g=vec2(x,y-lift*.05)*vec2(46.)+ptr*.10; vec2 id=floor(g); float r=hash(id); if(r>.70){ vec2 o=vec2(hash(id+7.),hash(id+13.))*.7+.15; float d=length(fract(g)-o), b=pow(hash(id+21.),4.); float tw=.72+.28*sin(T*(.6+2.*r)+r*90.); float s=(.020+.034*b)*max(1.,900./R.y); col+=stars*tw*(.34+.95*b)*smoothstep(s,s*.25,d)*vec3(1.,.93,.86)*smoothstep(.72,.10,sy); } }
  float cl=noise(vec2(x*1.7+T*.010,sy*15.))*.62+noise(vec2(x*4.1-T*.006,sy*34.+5.))*.38; float band=smoothstep(.02,.30,sy)*(1.-smoothstep(.44,.60,sy)); col=mix(col,mix(P[11],P[2],.45),smoothstep(.56,.86,cl)*.26*band*(1.-moon*.8)*(1.-.72*stars));
  // sun
  vec2 sp=vec2(vx+(sun.x-.76),sun.y+lift*.05)-ptr*vec2(.004,.003); float sd=length(vec2(x,y)-sp); float px=1./R.y; float disc=smoothstep(px,-px,sd-sunR);
  float so=max(0.,sd-max(0.,sunR-.105)); col+=P[12]*(exp(-so*so*9.)*.34+exp(-so*4.2)*.26+.20*kick*exp(-max(0.,sd-sunR)*13.)); col=mix(col,P[11]+.05*kick,disc);
  float lamp=0.; vec3 fire=vec3(1.,.77,.42);
  for(int i=0;i<6;i++){ float z=Z[i]-cam; if(z<.05) continue; float s=Z[i]/z, u=(x-vx+ptr.x*.030/z)/s+.76, yy=(y-HC-(lift*.55+ptr.y*.014)/z-rise*(1.+.22*float(i)))/s+HC, pw=.75*px/s;
    if(yy>.30){ float h=top(u,i), hs=calmTop(u,i); if(s>1.6) h+=((noise(vec2(u*210.,float(i)))-.5)*.0060+(noise(vec2(u*640.,float(i)+9.))-.5)*.0022)*smoothstep(1.6,3.,s); float d=yy-h, ds=yy-hs;
      if(i==3&&win>0.){ // a small house, its feet behind the ridge in front of it
        float cs=.0145; vec2 c=(vec2(u,yy)-vec2(cab,top(cab,i)+.006))/cs; float e=pw/cs; vec2 b=abs(c-vec2(0.,-.55)); float body=smoothstep(e,-e,max(b.x-1.35,b.y-.75)); float ro=smoothstep(e,-e,max(abs(c.x)*.62+(-1.30-c.y)*1.-(-.0)-.98,c.y+1.22)); float ch=smoothstep(e,-e,max(abs(c.x-.72)-.17,abs(c.y+1.95)-.42));
        float wall=max(max(body,ro),ch); col=mix(col,P[8]*.62,wall); vec2 w0=abs(c-vec2(-.55,-.58))-vec2(.29,.34), w1=abs(c-vec2(.45,-.58))-vec2(.29,.34); float wn=max(smoothstep(e,-e,max(w0.x,w0.y)),smoothstep(e,-e,max(w1.x,w1.y))); float bars=smoothstep(e,-e,min(min(abs(c.x+.55),abs(c.x-.45)),abs(c.y+.58))-.035); lamp=max(lamp,wn*(1.-.7*bars)*win); float far=length(c-vec2(-.05,-.58)); lamp+=win*(.30+.25*kick)*exp(-far*far*.050)*(1.-wn)*.62; }
      float ink_=d; float cover_=smoothstep(-pw,pw,d); if(i>2){ float n=i==3?95.:i==4?64.:44., size=i==3?.026:i==4?.036:.050; if(d>-.08&&d<.02) cover_=max(cover_,firs(vec2(u,yy),i,n,size,pw)); }
      if(i>0) col*=mix(vec3(1.),.46+.85*P[8],exp(-max(0.,-ds)*s*19.)*.62*(1.-cover_));
      if(cover_>0.){ float dir=u<sun.x?1.:-1., h2=top(u+dir*.006,i), face=sat(.5+(h2-h)*55.), far=1.-float(i)/5.; vec3 c=P[4+i];
        c=mix(c,P[10],(.12+.50*far)*smoothstep(.02,.30,ds)); c+=P[12]*far*far*.16*exp(-length(vec2(u,yy)-vec2(sun.x,sun.y))*3.2); // mist gathers low, light near the sun
        float rim=exp(-max(d,0.)*s*R.y*.55)*step(0.,d); c=mix(c,mix(P[12],P[11],.4),rim*face*(.20+.42*far)*(1.-moon*.55)); c*=1.+.035*(noise(vec2(u,yy)*vec2(260.,190.)*min(1.,2./s))-.5); lamp*=1.-cover_; col=mix(col,c,cover_); } }
    if(i==0&&ga>0.){ float a=0.; vec2 q=vec2(x,y); for(int k=0;k<9;k++){ vec2 e=(q-gd[k].xy)/gd[k].zw; if(e.x>0.&&e.x<1.&&e.y>0.&&e.y<1.) a=max(a,textureLod(letters,mix(gs[k].xy,gs[k].zw,e),max(0.,log2(410./(gd[k].z*R.y)))).a); } a*=ga; vec3 t=mix(ink,inkSun,disc); col=mix(col,t+.06*kick,a); } }
  col*=1.-dark; col+=fire*lamp*(1.-.12*dark);
  // Beat Glow, around the window of the browser
  if(glow.x+glow.y>.002){ vec2 q=gl_FragCoord.xy/R.y; q.y=1.-q.y; float W=asp, near=min(min(q.x,W-q.x),min(q.y,1.-q.y)); float un=max(R.x,R.y)/R.y*.62, reach=.150*un;
    vec2 nd=abs(q-vec2(W*.5,0.))-vec2(notch,.036)+.013; float isl=length(max(nd,0.))+min(max(nd.x,nd.y),0.)-.013; float rd=min(near,abs(isl)); float an=atan(q.y-.5,(q.x-W*.5)/W);
    for(int k=0;k<2;k++){ float lv=k==0?glow.x:glow.y, ps=1.+(k==0?glow.z:glow.w); vec3 c=k==0?g0:g1; float a=0., rr=reach*ps;
      if(gstyle.x>.003){ float aw=rd-.0042*un; float v=aw<=0.?1.:(.56*exp(-aw/(.0088*un))+.40*exp(-aw/(.040*un*ps)))*sat(1.-pow(aw/(.24*un),2.)); float w=.5+.5*cos(an-(k==0?gang.x:gang.y)); a+=gstyle.x*v*mix(.16,1.,w*w); }
      if(gstyle.y>.003){ float side=min(q.x,W-q.x)/rr, vert=min(q.y,1.-q.y)/rr; a+=gstyle.y*(k==0?1.-(1.-edge(side))*(1.-edge(vert)):edge(side)); }
      if(gstyle.z>.003){ vec2 m=vec2(min(q.x,W-q.x),k==0?min(q.y,1.-q.y):q.y); a+=gstyle.z*edge(length(m)/(rr*2.7)); }
      if(gstyle.w>.003){ vec2 m=vec2(min(q.x,W-q.x)/(rr*1.05),(q.y-.5)/((k==0?.48:.27)*ps)); a+=gstyle.w*edge(length(m)); }
      a=sat(a*lv); col=col*(1.-a*.55)+c*a; } }
  done(col); }`;
// ---- liquid glass over the cover, as in the app. The sixth drop follows the pointer
const GLASS = HEAD + `uniform vec4 list[6]; uniform sampler2D cover; uniform float night,hush,moon; uniform vec3 tint;
vec3 swell(vec2 p,float t){ vec3 sum=vec3(0.); vec3 waves[5]=vec3[5](vec3(2.1,1.3,.30),vec3(-1.4,2.6,.24),vec3(3.3,-1.9,.15),vec3(1.1,4.3,.10),vec3(-4.6,-2.7,.07)); float speeds[5]=float[5](.23,.19,.31,.27,.37); vec2 q=p;
  for(int i=0;i<5;i++){ float angle=dot(q,waves[i].xy)+t*speeds[i]+float(i)*1.9; float push=cos(angle)*waves[i].z; sum.x+=sin(angle)*waves[i].z; sum.yz+=push*waves[i].xy; q+=push*normalize(waves[i].xy)*.42; } return sum; }
vec3 drops(vec2 p){ vec3 all=vec3(10.,0.,0.); for(int i=0;i<6;i++){ if(list[i].z<=.001) continue; vec2 away=p-list[i].xy; float reach=max(.0001,length(away)); vec3 one=vec3(reach-list[i].z,away/reach); const float k=.34; float h=sat(.5+.5*(all.x-one.x)/k); all=vec3(mix(all.x,one.x,h)-k*h*(1.-h),mix(all.yz,one.yz,h)); } return all; }
vec3 look(vec2 uv,float soft){ return textureLod(cover,uv,soft).rgb; }
void main(){ vec2 at=vec2(gl_FragCoord.x,R.y-gl_FragCoord.y); float t=T; vec2 middle=R*.5; float unit=min(middle.x,middle.y); vec2 p=(at-middle)/unit; vec2 room=middle/unit;
  if(night>.995){ float r=length(p/vec2(max(1.,room.x*.9),max(1.,room.y*.9))); vec3 c=tint*tint*.20*(1.+.35*kick)*pow(sat(1.-r),1.6); done(c); return; }
  float fill=max(room.x,room.y)*1.08; vec2 drift=.035*vec2(sin(t*.09),cos(t*.07));
  vec3 wave=swell(p,t); vec3 glass=drops(p+wave.yz*.030); float d=glass.x; vec2 edge=glass.yz/max(.05,length(glass.yz)); float pixel=1.2/unit; float inside=smoothstep(-pixel,pixel,-d);
  float width=.17; float rim=sat(1.+d/width); float bend=1.-sqrt(max(0.,1.-rim*rim)); vec2 open=p+wave.yz*.105; vec2 lens=p*.88+wave.yz*.040-edge*bend*.26;
  vec2 uv=(open/fill+drift)*.5+.5; float words=(1.-smoothstep(.35,1.05,length(p/vec2(room.x*.86,.80))))*hush; vec3 color=mix(look(uv,1.),look(uv,4.6),.18+.52*words); color*=.80-.26*words;
  vec2 sun=vec2(-.55,-.83); float lit=dot(wave.yz,sun); color*=1.+.26*lit; float fold=(lit-.62-.18*wave.x)*6.5; float gleam=exp(-fold*fold); color+=(.045+color*.55)*gleam*(1.-.6*words);
  if(inside>0.){ float split=.008*bend; uv=(lens/fill+drift)*.5+.5; vec3 seen=vec3(look(uv-edge*split,.4).r,look(uv,.4).g,look(uv+edge*split,.4).b); float facing=dot(edge,sun); float line=smoothstep(-.020,-.003,d); seen=seen*(.92-.16*bend)+.012;
    seen+=line*(.05+.60*pow(sat(facing),2.5)+.30*pow(sat(-facing),4.)); seen+=.16*pow(rim,3.)*pow(sat(facing),2.)+.09*pow(rim,4.)*pow(sat(-facing),2.); color=mix(color,seen,inside); }
  float shade=drops(p+wave.yz*.030-vec2(.012,.035)).x; color*=1.-(1.-inside)*.38*exp(-max(0.,shade)*10.);
  float bright=dot(color,vec3(.2126,.7152,.0722)); float limit=.44-.25*words; float held=bright>limit?limit+limit*(1.-exp(-(bright-limit)/limit)):bright; color=max(vec3(0.),mix(vec3(bright),color,1.16));
  float cream=sat((min(color.r,color.g)-color.b)/max(.001,color.r)*4.)*smoothstep(-.02,.06,color.r-color.g); float dk=held/max(.001,bright)*mix(.80-.26*words,.90,inside);
  color=sat(color*(held/max(.001,bright))*pow(vec3(dk),vec3(-.34,.20,.56)*cream)); color*=1.-.30*smoothstep(.85,2.,length(p/vec2(room.x/1.4,1.))); color*=1.+.10*kick;
  if(night>0.){ float r=length(p/vec2(max(1.,room.x*.9),max(1.,room.y*.9))); color=mix(color,tint*tint*.20*pow(sat(1.-r),1.6),night); } done(color); }`;
// ---- the desktop: a wash of the cover's colors, and a record whose grooves catch two lights
const DESK = HEAD + `uniform sampler2D cover,soft,labelB; uniform float wash,angle,ra,dawn,side_; uniform vec3 rec,sunC; uniform vec2 light,flip; uniform vec4 ring;
void main(){ float asp=R.x/R.y; vec2 p=vec2(gl_FragCoord.x/R.y,1.-gl_FragCoord.y/R.y), m=vec2(asp*.5,.5); float side=max(asp,1.); vec3 col=vec3(.03,.02,.04);
  vec4 L[4]=vec4[4](vec4(1.5,0.,.052,0.),vec4(1.15,1.57,-.087,1.),vec4(.95,3.49,.122,2.6),vec4(.75,.70,-.157,4.1)); vec2 O[4]=vec2[4](vec2(.06,.05),vec2(.28,.24),vec2(.30,.26),vec2(.26,.30)); vec2 F[4]=vec2[4](vec2(.088,.118),vec2(.153,.106),vec2(.170,.203),vec2(.217,.146));
  for(int i=0;i<4;i++){ vec2 c=m+vec2(asp,1.)*O[i]*vec2(sin(T*F[i].x+L[i].w),-sin(T*F[i].y+L[i].w*1.6)); float a=-L[i].y+T*L[i].z; vec2 q=(p-c)/(side*L[i].x); q=mat2(cos(a),-sin(a),sin(a),cos(a))*q; float k=smoothstep(.5,.17,length(q)); if(i==0) k=1.; col=mix(col,texture(soft,q+.5).rgb,k); }
  col*=.80; col*=1.-.42*smoothstep(.30,.80,length((p-m)/vec2(asp,1.))); vec3 low=col*.30+vec3(.012,.004,.02); col=mix(low,col,wash);
  float c0=flip.x, s0=flip.y; vec2 raw=(p-rec.xy)/rec.z; float den=c0-.30*s0*raw.y; float v0=raw.y/(abs(den)<.0005?.0005:den); vec2 q=vec2(raw.x*(1.+.30*v0*s0),v0); // tipped towards you or away
  float l=length(q), fw=1.5/(R.y*rec.z), fa=fw/max(.035,abs(c0)); if(ra>0.){ float sh=length(raw/vec2(1.,max(.12,abs(c0)))-vec2(0.,.07)); col*=1.-.62*ra*smoothstep(1.24,.86,sh); }
  float edgeOn=ra*(1.-smoothstep(.0,.10,abs(c0)))*smoothstep(1.002,.998,abs(raw.x))*smoothstep(.0075+fw,.0045,abs(raw.y)); // its thickness, seen from the side
  if(ra>0.&&l<1.+fa){ vec2 e=q/max(l,1e-4), tn=vec2(-e.y,e.x); vec3 v=normalize(vec3(-q*.22,1.)); vec3 c=vec3(.010,.008,.013); float big=smoothstep(.5,1.,rec.z); float fine=.5+.5*sin(l*mix(760.,1500.,big)), track=smoothstep(0.,.03,abs(fract(l*8.+.1)-.5)); fine=mix(fine,.5,sat(fw*210.)); fine=mix(fine,.5+.5*noise(vec2(l*900.,3.)),.35*big);
    vec3 A=vec3(1.,.72,.55),B=vec3(.74,.38,.62); vec2 lt=light+vec2(0.,s0*1.4); for(int i=0;i<2;i++){ vec3 s=normalize(i==0?vec3(lt*1.1,.62):vec3(-lt.y*.9+.2,lt.x*.8+.35,.5)); vec3 h=normalize(s+v); float th=dot(tn,h.xy); float g=pow(max(0.,1.-th*th),i==0?64.:38.); c+=g*(i==0?A:B)*(.30+.66*fine)*(.35+.65*track)*(i==0?.44:.30)*(1.-.42*big)*(1.+.45*kick); }
    c+=.05*A*smoothstep(1.-6.*fw,1.-2.*fw,l); c+=big*.10*A*exp(-(1.-l)*46.); c*=smoothstep(.40,.43,l)*.75+.25; float lb=.36; vec3 ember=mix(vec3(.44,.15,.15),vec3(.97,.60,.40),smoothstep(0.,.55,dawn)); ember=mix(ember,sunC,smoothstep(.5,1.,dawn));
    if(side_>.5){ c+=mix(ember,vec3(1.,.55,.40),.75*smoothstep(.4,.8,dawn))*(.10+.9*dawn)*exp(-max(0.,l-lb)*mix(9.,2.6,dawn))*(.55+.45*fine)*(.42+.35*kick); float rg=length(p-ring.xy)-ring.z; c+=mix(A,vec3(1.,.55,.62),.5)*ring.w*exp(-rg*rg*900.)*(.4+.6*fine)*.9; }
    if(l<lb+fa*2.){ float ca=cos(angle),sa=sin(angle); vec2 k=mat2(ca,-sa,sa,ca)*(side_>.5?vec2(q.x,-q.y):q)/lb*.5+.5; vec3 b; if(side_>.5){ float ink=texture(labelB,k).r*(1.-smoothstep(.55,.9,dawn)); b=ember*(1.-.16*smoothstep(.2,1.,l/lb)*(1.-dawn))*(1.+.10*kick); b=mix(b,ember*.22,ink); } else { b=texture(cover,k).rgb; b*=.93+.10*dot(e,light); b=mix(b,vec3(.05,.02,.06),smoothstep(.955,.975,l/lb)*.9); } c=mix(b,c,smoothstep(lb-fa,lb+fa,l)); }
    c=mix(low,c,mix(smoothstep(.026-fa,.026+fa,l),1.,big)); col=mix(col,c,smoothstep(1.+fa,1.-fa,l)*ra); }
  col=mix(col,vec3(.72,.42,.36)*(.55+.45*smoothstep(1.,.2,abs(raw.x-.3))),edgeOn);
  done(col); }`;

// The colors of three times of day: four of sky, six of paper, mist, sun, light. The first set is the cover's own.
const DAY = [['#251a48', '#91538d', '#ef876c', '#f2a478', '#a34f6c', '#83405d', '#61314c', '#46263d', '#2b1a2f', '#120d1f', '#e58a72', '#fdeabf', '#e0854a'],
  ['#06050f', '#0e0b22', '#1d1538', '#33224e', '#271b40', '#1f1635', '#18112b', '#110c21', '#0b0817', '#05040c', '#3c2856', '#f6e8d2', '#3f2f5e'],
  ['#7f9fd2', '#c4b7d8', '#f7cdb5', '#ffdfb8', '#d99a97', '#c07a86', '#9c5b76', '#744261', '#4b2c4d', '#2a1836', '#ffdcc4', '#fffbee', '#a8683c']]
  .map(d => d.map(h => { const n = parseInt(h.slice(1), 16); return [(n >> 16) / 255, (n >> 8 & 255) / 255, (n & 255) / 255]; }));

// the other label: only its print, the color comes from the light
const labelB = () => { const S = 2048, c = canvas(S, S), x = c.getContext('2d'); x.fillStyle = '#000'; x.fillRect(0, 0, S, S); x.strokeStyle = x.fillStyle = '#fff'; x.translate(S / 2, S / 2); for (const [r, w] of [[.955, 5], [.70, 3]]) { x.lineWidth = w; x.beginPath(); x.arc(0, 0, r * S / 2, 0, 7); x.stroke(); }
  const round = (text, r, size, w) => { x.font = `${w} ${size}px system-ui, -apple-system, "Segoe UI", sans-serif`; x.textAlign = 'center'; const all = [...text], wide = all.map((_, i) => x.measureText(text.slice(0, i)).width), full = x.measureText(text).width; all.forEach((ch, i) => { x.save(); x.rotate((wide[i] + x.measureText(ch).width / 2) / full * Math.PI * 2); x.fillText(ch, 0, -r * S / 2); x.restore(); }); };
  round('Late Light   ·   Violet Station   ·   Side B   ·   Late Light   ·   Violet Station   ·   Side B   ·   ', .80, 104, 800); round('Turn it over and let it play until the morning.     Turn it over and let it play until the morning.     Turn it over and let it play until the morning.     ', .62, 54, 600); return c; };

AT.World = class {
  constructor(cv) { this.cv = cv; const gl = this.gl = cv.getContext('webgl2', { alpha: false, antialias: false, powerPreference: 'high-performance' }); if (!gl) throw Error('no webgl2'); gl.bindVertexArray(gl.createVertexArray()); gl.enable(gl.BLEND); gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
    const VS = '#version 300 es\nvoid main(){ gl_Position=vec4(gl_VertexID==1?3.:-1.,gl_VertexID==2?3.:-1.,0.,1.); }', start = fs => { const p = gl.createProgram(), all = [[gl.VERTEX_SHADER, VS], [gl.FRAGMENT_SHADER, fs]].map(([k, s]) => { const o = gl.createShader(k); gl.shaderSource(o, s); gl.compileShader(o); gl.attachShader(p, o); return o; }); gl.linkProgram(p); return { p, all }; };
    this.raw = { land: start(LAND), glass: start(GLASS), desk: start(DESK) }; // the driver prepares all three at the same time
    const c = AT.cover, N = AT.RN, half = new Float32Array(N * 12); half.set(AT.ridges.map(v => v - .7)); for (let l = 0; l < 6; l++) { let a = half.subarray(l * N, l * N + N); for (let q = 0; q < 3; q++) { const b = new Float32Array(N), R = 22; let sum = 0; for (let i = -R; i <= R; i++) sum += a[Math.max(0, i)]; for (let i = 0; i < N; i++) { b[i] = sum / (2 * R + 1); sum += a[Math.min(N - 1, i + R + 1)] - a[Math.max(0, i - R)]; } a = b; } half.set(a, (l + 6) * N); } this.t = { ridge: this.tex(gl.LINEAR, () => gl.texImage2D(gl.TEXTURE_2D, 0, gl.R16F, N, 12, 0, gl.RED, gl.FLOAT, half)), cover: this.pic(c), soft: this.pic(AT.soft), labelB: this.pic(labelB()), letters: this.tex(gl.LINEAR, () => gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array(4))) }; this.ready = {}; }
  tex(filter, fill) { const gl = this.gl, t = gl.createTexture(); gl.activeTexture(gl.TEXTURE0); gl.bindTexture(gl.TEXTURE_2D, t); fill(); for (const [k, v] of [[gl.TEXTURE_MIN_FILTER, filter], [gl.TEXTURE_MAG_FILTER, gl.LINEAR], [gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE], [gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE]]) gl.texParameteri(gl.TEXTURE_2D, k, v); return t; }
  pic(c) { const gl = this.gl, t = this.tex(gl.LINEAR_MIPMAP_LINEAR, () => { gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, gl.RGBA, gl.UNSIGNED_BYTE, c); gl.generateMipmap(gl.TEXTURE_2D); }); gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.MIRRORED_REPEAT); gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.MIRRORED_REPEAT); return t; }
  letters(c) { this.t.letters = this.pic(c); }
  use(name) { const gl = this.gl; let q = this.ready[name]; if (!q) { const { p, all } = this.raw[name]; if (!gl.getProgramParameter(p, gl.LINK_STATUS)) throw Error(name + ': ' + all.map(o => gl.getShaderInfoLog(o)).join('') + gl.getProgramInfoLog(p)); q = this.ready[name] = { p, u: {} }; for (let i = 0; i < gl.getProgramParameter(p, gl.ACTIVE_UNIFORMS); i++) { const a = gl.getActiveUniform(p, i); q.u[a.name.replace('[0]', '')] = [gl.getUniformLocation(p, a.name), a.type, a.size]; } } gl.useProgram(q.p); return q.u; }
  set(u, v) { const gl = this.gl; let unit = 0; for (const n in v) { const q = u[n]; if (!q) continue; const [l, type, size] = q, x = v[n]; if (type === gl.SAMPLER_2D) { gl.activeTexture(gl.TEXTURE0 + unit); gl.bindTexture(gl.TEXTURE_2D, x); gl.uniform1i(l, unit++); } else if (type === gl.FLOAT) size > 1 ? gl.uniform1fv(l, x) : gl.uniform1f(l, x); else if (type === gl.FLOAT_VEC2) gl.uniform2fv(l, x); else if (type === gl.FLOAT_VEC3) gl.uniform3fv(l, x); else gl.uniform4fv(l, x); } }
  resize(w, h) { if (this.cv.width !== w || this.cv.height !== h) { this.cv.width = w; this.cv.height = h; } }
  colors(k) { const a = DAY[Math.min(2, Math.floor(k))], b = DAY[Math.min(2, Math.floor(k) + 1)], f = k - Math.floor(k), out = this.pal ??= new Float32Array(39); a.forEach((c, i) => c.forEach((v, j) => { out[i * 3 + j] = mix(v, b[i][j], f); })); return out; }
  // s: what to show. Each scene has its own strength; the lowest one is drawn whole
  draw(s) { const { gl, cv } = this, base = { R: [cv.width, cv.height], ptr: s.ptr, T: s.T, kick: s.kick }; gl.viewport(0, 0, cv.width, cv.height); const list = [['land', s.land], ['glass', s.glass], ['desk', s.desk]].filter(q => q[1] > .002); let from = 0; list.forEach((q, i) => { if (q[1] > .998) from = i; });
    if (!list.length) { gl.clearColor(0, 0, 0, 1); gl.clear(gl.COLOR_BUFFER_BIT); return; } if (list[from][1] <= .998) { gl.clearColor(0, 0, 0, 1); gl.clear(gl.COLOR_BUFFER_BIT); }
    for (const [name, a] of list.slice(from)) { const u = this.use(name); this.set(u, base); this.set(u, { alpha: a > .998 ? 1 : a }); if (name === 'land') this.set(u, { ...s.l, P: this.colors(s.l.pal), ridge: this.t.ridge, letters: this.t.letters }); else if (name === 'glass') this.set(u, { ...s.g, cover: this.t.cover }); else this.set(u, { ...s.d, cover: this.t.cover, soft: this.t.soft, labelB: this.t.labelB, sunC: Array.from(this.colors(s.l.pal).slice(33, 36)) }); gl.drawArrays(gl.TRIANGLES, 0, 3); } }
};
// where the five drops of the app are, in units of half the short side, and one more under the pointer
AT.drops = (w, h, time, hand) => { const m = Math.min(w, h), room = [w / m, h / m], out = []; for (const [r, lap, start, wander] of [[.33, 190, 2.3, 41], [.25, -260, 5.6, 53], [.19, 140, 4.0, 37], [.14, 230, .9, 47], [.09, -170, 3.1, 31]]) { const a = time * 2 * Math.PI / lap + start, reach = .80 + .07 * Math.sin(time * 2 * Math.PI / wander + start * 3); out.push(room[0] * Math.cos(a) * reach, room[1] * Math.sin(a) * reach, r * (1 + .06 * Math.sin(time * .33 + start)), 0); } out.push(...hand, 0); return out; };
}
