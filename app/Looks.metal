#include <metal_stdlib>
using namespace metal;
// P(name) reads a setting. The engine writes the p_name indexes above this file.
struct U { float t; float h; float2 hero; float2 lens; float dark; float front; float drain, glow, flash; float one; float4 amb; float2 scroll, dv, sun; float gate, cut, hires, known, pocket; float p[64]; };
#define P(n) u.p[p_##n]
typedef texture2d<float,access::read> R; typedef texture2d<float,access::sample> S; typedef texture2d<float,access::write> W;
constexpr sampler lin(coord::normalized,address::clamp_to_edge,filter::linear);
constexpr sampler nst(coord::normalized,address::clamp_to_edge,filter::nearest);
static float luma(float3 c){return dot(c,float3(.25,.625,.125));}
static uint2 cl(int2 q,constant U&u){return uint2(clamp(q,int2(0),int2(255,int(u.h)-1)));}
static float3 px(R t,int2 q,constant U&u){return t.read(cl(q,u)).rgb;}
static bool isHero(float4 k){return k.a>.25&&k.a<.75;}
static bool same(float3 a,float3 b){return all(abs(a-b)<.002);}
static float h21(float2 p){p=fract(p*float2(123.34,456.21));p+=dot(p,p+45.32);return fract(p.x*p.y);}
static float noise(float2 p){float2 i=floor(p),f=fract(p);f=f*f*(3-2*f);return mix(mix(h21(i),h21(i+float2(1,0)),f.x),mix(h21(i+float2(0,1)),h21(i+1),f.x),f.y);}
static float fbm(float2 p){return noise(p)*.5+noise(p*2.03+7)*.3+noise(p*4.1+19)*.2;}

// ---- 1. Clean-up, Layer Lens, and what each pixel is: r sprite, g front scenery, b status display,
//         a half for the hero and 0 for scenery drawn in front of the hero
kernel void prep(R src[[texture(0)]],R lens[[texture(1)]],texture2d<uint,access::read> tag[[texture(2)]],W base[[texture(3)]],W cls[[texture(4)]],constant U&u[[buffer(0)]],uint2 g[[thread_position_in_grid]]){
  if(g.y>=uint(u.h)){base.write(float4(0),g);cls.write(float4(0),g);return;}
  int2 q=int2(g); float3 c=px(src,q,u);
  if(P(ded)>.5){
    #define N(x,y) px(src,q+int2(x,y),u)
    float3 n=N(-1,0); bool alt=same(n,N(1,0))&&!same(n,c)&&(same(N(2,0),c)||same(N(-2,0),c)),ok=false;
    for(int s=-1;s<=1;s+=2){float3 a=N(0,s),b=N(-1,s),d=N(1,s); ok=ok||(same(a,n)&&same(b,c)&&same(d,c))||(P(ded)>1.5&&same(a,c)&&same(b,n)&&same(d,n));}
    if(alt&&ok)c=(c+n)*.5;
  }
  uint t=tag.read(g).r; bool sp=t&1,b1=t&2,b2=t&4,b3=t&8;
  if(P(lens)>.5){
    float2 d=float2(q)-u.lens; bool in=P(area)<.5?dot(d,d)<48*48:P(area)<1.5?q.x>=128:true;
    if(P(lens)>6.5){int z=q.x>>6;in=z>0;}   // the engine fills the lens texture with the split
    if(in)c=lens.read(g).rgb;
  }
  bool hud=(u.one>1.5)&&b3; if(P(hudspr)>.5&&sp&&((q.x<30&&q.y<104)||q.y<20||q.x>232&&q.y<60))hud=true;
  sp=sp&&!hud; bool over=!sp&&!hud&&t&32&&int(u.front)&4,fr=over||(!sp&&!hud&&((int(u.front)&1&&b1)||(int(u.front)&2&&b2)));
  base.write(float4(c,1),g); cls.write(float4(sp,fr,hud,over?0.:sp&&t&64?.5:1.),g);
}

// ---- 2. Light sources at a quarter of the size, using last frame's blur to skip big bright areas
kernel void emitq(R base[[texture(0)]],R cls[[texture(1)]],S prev[[texture(2)]],W o[[texture(3)]],W m[[texture(4)]],constant U&u[[buffer(0)]],R last[[texture(5)]],uint2 g[[thread_position_in_grid]]){
  float3 e=0; float br=0; float3 k=0; float T=mix(.58,.46,u.dark); float2 uv=(float2(g)+.5)/float2(64,60);
  float wide=prev.sample(lin,uv).a; float loc=smoothstep(.40,.16,wide);
  for(int j=0;j<4;j++)for(int i=0;i<4;i++){uint2 q=g*4+uint2(i,j); if(q.y>=uint(u.h))continue; float4 c=cls.read(q); k+=c.rgb; if(c.b>.5)continue;
    float3 a=base.read(q).rgb; float mx=max3(a.r,a.g,a.b),sat=(mx-min3(a.r,a.g,a.b))/max(mx,.004); float s=smoothstep(T,1.,mx)*max(clamp(sat*1.7-.3,0.,1.),.7*smoothstep(.9,1.,mx)); br+=mx>T&&(sat>.3||mx>.93); e+=a*s;}
  float3 was=last.read(g).rgb; e=e/16*loc; e=mix(was,e,u.cut>.5?1.:select(float3(.16),float3(.5),e>was)); o.write(float4(e,br/16),g); m.write(float4(k/16,1),g);
}
kernel void blur(S i[[texture(0)]],W o[[texture(1)]],constant float4&d[[buffer(0)]],uint2 g[[thread_position_in_grid]]){
  float2 z=float2(o.get_width(),o.get_height()),uv=(float2(g)+.5)/z; float4 s=0; float w=0; int r=int(ceil(d.z*2.6));
  for(int k=-r;k<=r;k++){float a=exp(-k*k/(2*d.z*d.z)); s+=a*i.sample(lin,uv+d.xy*k/z); w+=a;} o.write(s/w,g);
}

// Light that travels: every point looks around in 32 directions for bright things, until something solid is in the way
kernel void bounce(S em[[texture(0)]],S cls[[texture(1)]],W o[[texture(2)]],constant U&u[[buffer(0)]],uint2 g[[thread_position_in_grid]]){
  float2 z=float2(256,240),f=(float2(g)+.5)*2; float3 sum=0; const int n=32; float j=fract(52.98*fract(dot(float2(g&3),float2(.0671,.00584)*37)));
  for(int d=0;d<n;d++){float a=(d+j)*6.2831853/n; float2 v=float2(cos(a),sin(a)); float T=1,x=2; float3 L=0;
    for(int i=0;i<22;i++){float ds=1.5+x*.13; float2 p=f+v*(x+ds*.5); if(any(p<0)||p.x>256||p.y>u.h)break; float4 k=cls.sample(lin,p/z); L+=T*em.sample(lin,p/z).rgb*min(ds,6.); T*=exp(-(k.g*.20+k.r*.07)*ds); x+=ds; if(T<.03)break;}
    sum+=L/(1+L*.25);}
  o.write(float4(sum/n,1),g);
}
// ---- 2b. What fast moves and glowing shots leave behind, kept in place while the camera moves
kernel void trails(R base[[texture(0)]],R cls[[texture(1)]],S t0[[texture(2)]],S l0[[texture(3)]],W t1[[texture(4)]],W l1[[texture(5)]],constant U&u[[buffer(0)]],uint2 g[[thread_position_in_grid]]){
  float2 uv=(float2(g)+.5-u.dv)/float2(256,240); float4 t=0,l=0; if(u.cut<.5&&all(uv>0)&&all(uv<1)){t=t0.sample(nst,uv);l=l0.sample(nst,uv);} t.a*=.88;l*=.84; if(l.a<.02)l=0;
  if(cls.read(g).r>.5){float3 a=base.read(g).rgb; if(u.gate>.05&&(u.known<.5||isHero(cls.read(g)))&&fmod(floor(u.t*60.1),4.)<.5)t=float4(a,u.gate); float mx=max3(a.r,a.g,a.b),s=(mx-min3(a.r,a.g,a.b))/max(mx,.004),e=smoothstep(.75,1.,mx)*smoothstep(.25,.6,s); if(e>l.a)l=float4(a,e);}
  t1.write(t,g);l1.write(l,g);
}
// ---- 3. Living mist: a small fluid simulation that moving sprites push around
kernel void fl_move(S v[[texture(0)]],S d[[texture(1)]],R c0[[texture(2)]],R c1[[texture(3)]],W vo[[texture(4)]],W dn[[texture(5)]],constant U&u[[buffer(0)]],uint2 g[[thread_position_in_grid]]){
  float2 z=float2(128,120),uv=(float2(g)+.5)/z; float2 a=v.sample(lin,uv).xy; float2 b=uv-(a+u.dv*.5)/z; float2 w=v.sample(lin,b).xy*.985; float D=d.sample(lin,b).x; if(u.cut>.5){w=0;D=.4;}
  int2 q=int2(g)*2; auto M=[&](R t,int x,int y){float s=0;for(int j=0;j<2;j++)for(int i=0;i<2;i++)s+=t.read(cl(q+int2(x+i,y+j),u)).r;return s*.25;};
  float2 gr=float2(M(c1,4,0)+M(c0,4,0)-M(c1,-4,0)-M(c0,-4,0),M(c1,0,4)+M(c0,0,4)-M(c1,0,-4)-M(c0,0,-4)); float dt=M(c1,0,0)-M(c0,0,0);
  w+=clamp(-dt*gr*1.6,-1.8,1.8); float n=fbm((uv-u.scroll/float2(256,240))*float2(5,4)+float2(u.t*.05,u.t*.013)); w+=float2(.012,-.004)*(n-.3);
  D=mix(D,smoothstep(.28,.75,n)*(.45+.75*uv.y),.012); D*=1-.05*M(c1,0,0); vo.write(float4(w,0,0),g); dn.write(float4(D),g);
}
kernel void fl_div(S v[[texture(0)]],W o[[texture(1)]],uint2 g[[thread_position_in_grid]]){
  float2 z=float2(128,120),uv=(float2(g)+.5)/z,x=float2(1/z.x,0),y=float2(0,1/z.y); o.write(float4(.5*(v.sample(lin,uv+x).x-v.sample(lin,uv-x).x+v.sample(lin,uv+y).y-v.sample(lin,uv-y).y)),g);}
kernel void fl_jac(S p[[texture(0)]],R d[[texture(1)]],W o[[texture(2)]],uint2 g[[thread_position_in_grid]]){
  float2 z=float2(128,120),uv=(float2(g)+.5)/z,x=float2(1/z.x,0),y=float2(0,1/z.y); o.write(float4((p.sample(lin,uv+x).x+p.sample(lin,uv-x).x+p.sample(lin,uv+y).x+p.sample(lin,uv-y).x-d.read(g).x)*.25),g);}
kernel void fl_proj(S v[[texture(0)]],S p[[texture(1)]],W o[[texture(2)]],uint2 g[[thread_position_in_grid]]){
  float2 z=float2(128,120),uv=(float2(g)+.5)/z,x=float2(1/z.x,0),y=float2(0,1/z.y); o.write(float4(v.sample(lin,uv).xy-.5*float2(p.sample(lin,uv+x).x-p.sample(lin,uv-x).x,p.sample(lin,uv+y).x-p.sample(lin,uv-y).x),0,0),g);}

// ---- 4. All light and atmosphere, one result per game pixel, so it stays pixel art
kernel void compose(R base[[texture(0)]],R cls[[texture(1)]],S near[[texture(2)]],S wide[[texture(3)]],S mblur[[texture(4)]],S mist[[texture(5)]],W o[[texture(6)]],S bnc[[texture(7)]],R tr[[texture(8)]],R lt[[texture(9)]],constant U&u[[buffer(0)]],uint2 g[[thread_position_in_grid]]){
  if(g.y>=uint(u.h)){o.write(float4(0,0,0,1),g);return;}
  int2 q=int2(g); float2 f=float2(q)+.5,uv=f/float2(256,240); float4 k=cls.read(g); float3 a=base.read(g).rgb,c=a; bool sp=k.r>.5,fr=k.g>.5,hud=k.b>.5,over=k.a<.25;
  if(hud){o.write(float4(a,1),g);return;}
  bool layers=int(u.front)&3,far=!sp&&!fr&&layers,shaded=far&&!(int(u.front)&8); auto C=[&](int x,int y){return cls.read(cl(q+int2(x,y),u));};
  // far layer falls out of focus, without picking up colors from what is in front of it
  if(far&&P(depth)+P(haze)>0){
    float3 s=0;float w=0;float sg=max(.05,P(depth)*2.);int r=P(depth)>0?3:0; for(int j=-r;j<=r;j++)for(int i=-r;i<=r;i++){float4 z=C(i,j);if(z.r+z.g+z.b>.5)continue;float e=exp(-(i*i+j*j)/(2*sg*sg));s+=e*px(base,q+int2(i,j),u);w+=e;}
    if(w>0)c=s/w; c=mix(c,float3(.55,.62,.75)*(.35+luma(c)),P(haze)*.55);
  }
  if(far&&P(rush)>0){float v=clamp(abs(u.dv.x)-1.5,0.,8.)*P(rush);if(v>.05){float3 s=0;float w=0;for(int i=-4;i<=4;i++){int2 z=q+int2(int(round(i*v*.6)),0);float4 y=cls.read(cl(z,u));if(y.r+y.g+y.b>.5)continue;s+=px(base,z,u);w++;}if(w>0)c=mix(c,s/w,.8);}}
  if(P(pop)>0&&!sp){float l=luma(c);c=mix(c,mix(float3(l),c,fr?.45:.3)*(fr?.85:.75),P(pop));}
  float4 mb=mblur.sample(lin,uv);
  if(P(shadow)>0){ // longer and softer when the sun is low
    float s=0,z=0; float2 w=u.sun; float sf=length(w)>8?1.6:1.;
    if(u.pocket>.5){if(!sp&&!over)s=C(-int(w.x),-int(w.y)).r;if(shaded)z=C(-int(w.x*1.5),-int(w.y*1.5)).g;} else{ // the Pocket reads one pixel, so its shadows have hard edges
    if(!sp&&!over){for(int j=-1;j<=1;j++)for(int i=-1;i<=1;i++)s+=C(int(round(i*sf-w.x)),int(round(j*sf-w.y))).r;s/=9;}
    if(shaded){for(int j=-2;j<=2;j++)for(int i=-2;i<=2;i++)z+=C(int(round(i*sf-w.x*1.5)),int(round(j*sf-w.y*1.5))).g;z/=25;}}
    c*=mix(float3(1),float3(.36,.38,.52),P(shadow)*max(s,z));
  }
  if(P(ao)>0){float z=shaded&&u.pocket<.5?mb.g*1.25:0; float s=0; if(!sp&&!over){for(int i=-2;i<=2;i++)s+=C(i,-1).r+C(i,-2).r*.6;s/=8;} c*=1-P(ao)*clamp(z*.75+s*.7,0.,.8);}
  float lh=0; if(P(relief)>0){ // brightness as height: slope toward the light gets lighter, in three flat steps
    auto H=[&](int x,int y){return luma(px(base,q+int2(x,y),u));}; float2 n=float2(H(1,0)+.5*H(1,1)+.5*H(1,-1)-H(-1,0)-.5*H(-1,1)-.5*H(-1,-1),H(0,1)+.5*H(1,1)+.5*H(-1,1)-H(0,-1)-.5*H(1,-1)-.5*H(-1,-1));
    float2 L=P(torch)>.01?normalize(u.hero-f+.01):float2(-.6,-.8); lh=clamp(-dot(n,L)*1.6,-1.,1.); lh=mix(lh,floor(lh*3+.5)/3,.5); c*=1+lh*.42*P(relief);
  }
  float3 E=near.sample(lin,uv).rgb*5.5+wide.sample(lin,uv).rgb*9; if(P(gi)>0)E=mix(E,bnc.sample(lin,uv).rgb*3.2,P(gi)); float halo=clamp(mb.r*5.,0.,1.);
  float2 d=u.hero-f; float dist=length(d),tl=0;
  if(P(torch)>0){
    float x=dist/P(torchr); tl=1/(1+3*x*x)*smoothstep(2.2,.6,x)*(1+.03*sin(u.t*5.3)*sin(u.t*3.1));
    if(P(cast)>0){float oc=0;const int n=40;for(int i=1;i<n;i++){float2 w=f+d*(float(i)/n);if(distance(w,f)<7||distance(w,u.hero)<8)continue;float4 z=cls.read(cl(int2(w),u));oc+=z.g+(isHero(z)?0.:z.r*.8);} tl*=mix(1.,exp(-oc*dist/float(n)*.16),P(cast));}
  }
  float bay=((q.x^q.y)&1)?.5:-.5,n=round(P(steps)); auto Q=[&](float v){return n>.5?floor(v*n+bay*.14+.5)/n:v;};
  float dk=u.dark; float3 lm=u.amb.rgb; float3 add=E*dk+float3(1,.82,.55)*halo*P(lantern)*.85*max(dk,.0);
  float am=max3(add.r,add.g,add.b); if(am>0.001)add*=Q(1.15*(1-exp(-am*.95)))/am; lm+=add; float tq=Q(tl); lm+=float3(1.,.74,.42)*tq*P(torch)*max(dk,.15);
  if(sp)lm=mix(lm,max(lm,float3(.92,.95,1.)),.45); // characters and enemies stay readable in the dark
  c*=min(lm,float3(1.45));
  float mx=max3(a.r,a.g,a.b),sat=(mx-min3(a.r,a.g,a.b))/max(mx,.004); float self=smoothstep(.5,1.,mx)*max(clamp(sat*1.7-.3,0.,1.),smoothstep(.85,1.,mx))*smoothstep(.40,.16,wide.sample(lin,uv).a);
  c=mix(c,max(c,a),self*dk);
  c+=E/(1+max3(E.r,E.g,E.b))*P(gi)*(1-dk)*.35*(.25+luma(c));
  if(!sp&&!over&&P(trail)>0){float4 z=tr.read(g);c=mix(c,z.rgb*.55+float3(.12,.22,.45),z.a*P(trail)*.6);}
  if(!sp&&P(ltrail)>0){float4 z=lt.read(g);c+=z.rgb*z.a*z.a*P(ltrail)*.7;}
  if(P(glow)>0)c+=P(glow)*(near.sample(lin,uv).rgb*1.5+wide.sample(lin,uv).rgb*2.2)*(1-.5*dk);
  bool chosen=P(who)<.5||u.known<.5; if(P(rim)>0&&sp&&(chosen||isHero(k))){ // edges facing the light
    float2 L=P(torch)>.01?normalize(d+.01):float2(-.6,-.8); float r=0,b=0; const int2 D[4]={int2(0,-1),int2(-1,0),int2(1,0),int2(0,1)};
    for(int i=0;i<4;i++)if(C(D[i].x,D[i].y).r<.5){float z=dot(float2(D[i]),L);r=max(r,z);b=max(b,-z);}
    float3 rc=mix(float3(1,.9,.7),float3(.62,.78,1.),P(torch)>.01?0.:dk); c=mix(c,rc*(.35+.75*luma(a)),clamp(r*1.35,0.,1.)*P(rim)*.8); if(r<.3)c*=1-.4*b*P(rim)*(1-dk);
  }
  if(P(rim)>0&&fr&&dk>.2){float r=max(1-C(0,-1).g-C(0,-1).r,0.)+.6*max(1-C(-1,0).g-C(-1,0).r,0.);c+=float3(.45,.6,.9)*clamp(r,0.,1.)*P(rim)*.28*dk*(.4+luma(a));}
  if(P(shafts)>0){ // follow the ray back up to the light and see what blocks it
    float T=1; for(int i=2;i<44;i+=1){int2 w=q-int2(i*3/2,i*3);if(w.y<0)break;float4 z=cls.read(cl(w,u));T*=1-.20*max(z.g,z.r*.6);} if(!layers)T=max(T,.55);
    float s=f.x-f.y*.5-(u.scroll.x-u.scroll.y*.5)*.12; float b=.5+.5*sin(s*.11+u.t*.28)*sin(s*.047-u.t*.17+1); b=Q(clamp(b*1.5-.25,0.,1.));
    c+=P(shafts)*.42*b*T*(sp||fr?.45:1.)*float3(1,.91,.67)*(.12+.88*clamp(c*2.3,0.,1.));
  }
  if(P(fog)>0){float m=Q(clamp(mist.sample(lin,uv).x,0.,1.)); float3 fc=float3(.62,.72,.85)*(luma(u.amb.rgb)*.75+.10)+E*.35+float3(1,.7,.4)*tl*P(torch)*.55; c=mix(c,fc,m*P(fog)*(sp?.18:fr?.38:.72));}
  if(P(motes)>0){float m=0;for(int l=0;l<3;l++){float sc=26+l*13;float2 v=f-u.scroll*(.6+.2*l)+float2(u.t*(5+l*3),sin(u.t*.5+l)*6-u.t*(3+l*1.5));float2 id=floor(v/sc);float2 ctr=(float2(h21(id+l*17),h21(id+l*31+5))*.8+.1)*sc;float2 e=floor(abs(fract(v/sc)*sc-ctr));float tw=.5+.5*sin(u.t*(1+h21(id)*2)+h21(id+3)*6.28);m+=(e.x+e.y<1?1.:0.)*tw;}
    c+=min(m,1.)*P(motes)*(float3(.55,.5,.38)*(1-.6*dk)+E*.5+float3(1,.75,.4)*tl*P(torch)*.6);}
  auto O=[&](int x,int y){float4 z=C(x,y);return z.r>.5&&(chosen||isHero(z));}; if(P(outline)>0&&!sp&&!over&&(O(0,1)||O(0,-1)||O(1,0)||O(-1,0)))c=mix(c,float3(1),P(outline));
  if(P(vign)>0){float2 v=(f-float2(128,u.h*.5))/float2(150,132);c*=1-P(vign)*.75*smoothstep(.45,1.5,length(v));}
  if(P(health)>.5){float2 e=abs(floor(f)-float2(128,112));float r=max(e.x,e.y)+floor(min(e.x,e.y)*.5);c=mix(c,float3(luma(c)),u.drain/16);c.r+=max(r-80,0.)*u.glow/32/255;c=mix(c,float3(1,.235,.157),floor(u.flash*.5)/64);}
  o.write(float4(clamp(c,0.,1.),1),g);
}

// ---- 5. Smoothing by voting, 4 dots per pixel each way
kernel void vote(R in[[texture(0)]],W o[[texture(1)]],constant U&u[[buffer(0)]],constant float*WT[[buffer(1)]],constant int&kind[[buffer(2)]],uint2 g[[thread_position_in_grid]]){
  if(g.y>=uint(u.h)*4)return; int2 q=int2(g>>2); int t=int((g.y&3)*4+(g.x&3)); float T=kind==1?95/255.:60/255.,ink=kind==2?.42:.1,paint=kind==1?1:0,aa=.1,keep=.45;
  half3 p[25]; for(int j=0;j<5;j++)for(int i=0;i<5;i++)p[j*5+i]=half3(px(in,q+int2(i-2,j-2),u)); const int c0[9]={6,7,8,11,12,13,16,17,18};
  bool flat=true; for(int a=0;a<9;a++)flat=flat&&all(p[c0[a]]==p[12]); if(flat){o.write(float4(float3(p[12]),1),g);return;}
  half S[9][25]; float sc[9]; int bd[9]; int m=4;
  for(int a=0;a<9;a++){half3 A=p[c0[a]]; for(int v=0;v<25;v++){half3 d=A-p[v];half Y=dot(d,half3(.25,.625,.125));half D=abs(Y)*1.5h+abs(d.r-Y)*.5h+abs(d.b-Y)*.35h;S[a][v]=max(0.h,1-D/half(T));}
    int z=0;for(int j=-1;j<=1;j++)for(int i=-1;i<=1;i++)z+=S[a][c0[a]+j*5+i]>.5h; float b=(1+ink*(1-dot(float3(A),float3(.25,.625,.125))))*(z<=2?1+keep:z==3?1+keep*.7:1.);
    sc[a]=0;bd[a]=0;for(int d=0;d<8;d++){float s=0;constant float*w=WT+(d*16+t)*25;for(int v=0;v<25;v++)s+=w[v]*S[a][v];if(s>sc[a]){sc[a]=s;bd[a]=d;}} sc[a]*=b*(a==4?1.02:1);}
  for(int a=0;a<9;a++)if(sc[a]>sc[m])m=a;
  int m2=-1;for(int a=0;a<9;a++)if(S[m][c0[a]]<=.3h&&(m2<0||sc[a]>sc[m2]))m2=a;
  float3 r[2];for(int z=0;z<2;z++){int e=z?m2:m;if(e<0){r[1]=r[0];continue;}float3 s=0;float n=0;constant float*w=WT+(bd[e]*16+t)*25;for(int v=0;v<25;v++){float ww=w[v]*S[e][v];n+=ww;s+=ww*float3(p[v]);}r[z]=mix(float3(p[c0[e]]),s/n,paint);}
  float x=0;if(m2>=0){float d=(sc[m]-sc[m2])/(sc[m]+sc[m2]);x=d>=aa?0:.5*(1-d/aa);} o.write(float4(sqrt(r[0]*r[0]*(1-x)+r[1]*r[1]*x),1),g);
}
// How far each pixel drifted from the original on average
kernel void drift(R in[[texture(0)]],R hi[[texture(1)]],W o[[texture(2)]],uint2 g[[thread_position_in_grid]]){float3 s=0;for(int j=0;j<4;j++)for(int i=0;i<4;i++)s+=hi.read(g*4+uint2(i,j)).rgb;o.write(float4(in.read(g).rgb-s/16,1),g);}

// ---- 6. Pick the smoothing for each layer, then tilt-shift and TV signal
static float3 core_smooth(R in,int2 q,int2 s,constant U&u){ // the filter in the test build
  float3 e=px(in,q,u); int sx=s.x<2?-1:1; float3 n=px(in,q+int2(sx,0),u),f=px(in,q-int2(sx,0),u),a=px(in,q+int2(0,-1),u),b=px(in,q+int2(0,1),u),na=px(in,q+int2(sx,-1),u),nb=px(in,q+int2(sx,1),u),fa=px(in,q+int2(-sx,-1),u),fb=px(in,q+int2(-sx,1),u);
  if(same(n,f)||same(a,b))return e; bool ta=same(e,na)&&same(e,nb)&&same(e,fa),tb=same(e,na)&&same(e,nb)&&same(e,fb); return (same(n,a)&&!ta)||(same(n,b)&&!tb)?(e+n)*.5:e;}
kernel void finish(R lit[[texture(0)]],S cls[[texture(1)]],texture2d_array<float,access::read> hi[[texture(2)]],texture2d_array<float,access::sample> dr[[texture(3)]],S lits[[texture(4)]],W o[[texture(5)]],R raw[[texture(6)]],R src[[texture(7)]],constant U&u[[buffer(0)]],uint2 g[[thread_position_in_grid]]){
  if(g.y>=uint(u.h)*4){o.write(float4(0,0,0,1),g);return;}
  int2 q=int2(g>>2),s=int2(g&3); float2 uv=(float2(g)+.5)/float2(1024,960); float4 k=clamp(cls.sample(lin,uv)*2-.5,0.,1.);
  auto F=[&](float w)->float3{int v=int(w+.5); if(v==0)return px(lit,q,u); if(v==1)return core_smooth(lit,q,s,u); float3 c=hi.read(g,v-2).rgb; 
    if(v>=5&&P(keep)>0){float3 r=dr.sample(lin,uv,v-5).rgb*1.6,lo=1,hh=0;for(int j=-1;j<=1;j++)for(int i=-1;i<=1;i++){float3 z=px(lit,q+int2(i,j),u);lo=min(lo,z);hh=max(hh,z);} c=clamp(c+r*P(keep)*smoothstep(.03,.12,length(r)),lo,hh);} return c;};
  float3 c=F(P(sm_bg)); if(P(sm_fr)!=P(sm_bg)&&k.g+k.r>0)c=mix(c,F(P(sm_fr)),u.front>.5?min(k.g+k.r,1.):0.); if(P(sm_sp)!=P(sm_bg)||P(sm_sp)!=P(sm_fr))c=mix(c,F(P(sm_sp)),min(k.r+k.b,1.)*step(.001,k.r+k.b));
  if(u.hires>.5&&P(tv)<.5&&P(lens)<.5){ // high-res scenes: everything above works on the picture at normal size, then the fine detail returns, as bright as its surroundings now are
    float3 w=src.read(uint2(q)).rgb,z=px(lit,q,u); c=clamp(c+(raw.read(uint2(g.x>>1,u.hires>1.5?g.y>>1:g.y>>2)).rgb-w)*clamp((luma(z)+.02)/(luma(w)+.02),0.,1.6),0.,1.);}
  if(P(tilt)>0){float y=abs(uv.y*240-u.hero.y),b=smoothstep(38.,105.,y)*P(tilt)*(1-k.b);if(b>.01){float3 a=0;float w=0;for(int j=-3;j<=3;j++)for(int i=-3;i<=3;i++){float e=exp(-(i*i+j*j)/6.);a+=e*lits.sample(lin,uv+float2(i,j)*b*1.1/float2(256,240)).rgb;w+=e;}c=mix(c,a/w,min(b*2.5,1.));c=mix(float3(luma(c)),c,1+.25*b);}}
  if(P(tv)>.5){int X=int(g.x>>1);auto Z=[&](int d){return px(lit,int2(clamp(X+d,0,511)>>1,q.y),u);};float3 ch=0;for(int d=-4;d<=3;d++)ch+=Z(-d-1+0);ch/=8;float3 l=P(tv)<1.5?Z(0):P(tv)<2.5?(Z(-1)+2*Z(0)+Z(1))/4:(Z(-2)+2*Z(-1)+2*Z(0)+2*Z(1)+Z(2))/8;c=clamp(ch+dot(l-ch,float3(.25,.625,.125)),0.,1.);}
  o.write(float4(c,1),g);
}
struct V{float4 p[[position]];float2 uv;};
vertex V vs(uint i[[vertex_id]],constant float4&r[[buffer(0)]]){float2 c=float2(i&1,i>>1);V v;v.p=float4(mix(r.xy,r.zw,c),0,1);v.uv=float2(c.x,1-c.y);return v;}
// The Pocket's screen at its real size has fewer display pixels than the core's picture, so shrink it as light
static float3 shrink(S t,float2 at,float2 f,float rows){
  float3 c=0; float n=0; for(int y=int(ceil(at.y-2*f.y-.5));y<=int(floor(at.y+2*f.y-.5));y++)for(int x=int(ceil(at.x-2*f.x-.5));x<=int(floor(at.x+2*f.x-.5));x++){
    float2 d=3.14159265*(float2(x,y)+.5-at)/f,w=select(sin(d)*sin(d/2)/(d*d/2),1.,abs(d)<1e-3); float3 v=t.read(uint2(clamp(x,0,int(t.get_width())-1),clamp(y,0,int(rows)-1))).rgb;
    c+=w.x*w.y*select(pow((v+.055)/1.055,2.4),v/12.92,v<=.04045);n+=w.x*w.y;}
  c=clamp(c/n,0.,1.); return select(1.055*pow(max(c,1e-9),1/2.4)-.055,12.92*c,c<=.0031308);}
fragment float4 still(V v[[stage_in]],S a[[texture(0)]]){return float4(a.read(uint2(v.uv*float2(a.get_width(),a.get_height()))).rgb,1);} // drawn at its own size
// x: compare position (0 off), y: used height of the picture, z: 1 raw picture only, -1 on the drawn Pocket
fragment float4 fs(V v[[stage_in]],S a[[texture(0)]],S b[[texture(1)]],constant float4&k[[buffer(0)]]){
  constexpr sampler sh(coord::normalized,address::clamp_to_edge,filter::linear); float2 uv=v.uv; bool raw=k.z>.5||uv.x<k.x; if(k.x>0&&abs(uv.x-k.x)<.0012)return float4(1);
  float2 z=raw?float2(b.get_width(),b.get_height()):float2(a.get_width(),a.get_height()); float2 w=float2(uv.x,uv.y*(raw?k.w:k.y)),t=w*z,f=fwidth(t); if(k.z<-.5&&all(f>1))return float4(raw?shrink(b,t,f,k.w*z.y):shrink(a,t,f,k.y*z.y),1); float2 s=floor(t)+clamp(fract(t)/max(f,1e-4),0.,.5)+clamp((fract(t)-1)/max(f,1e-4)+.5,0.,.5); s=mix(t,s,step(f,1)); return float4((raw?b:a).sample(sh,s/z).rgb,1);}

// ---- 7. The tube. Sizes are in millimeters on the glass, see docs/screens.md
struct Tube{int comp,kind,mono;float w,h,pitch,slot,vp,web,spot0,spotI,corner,conv,sag,veil,gamma,T;float M[9];float now[2],fall[4],keep[2][4];float wire[2];float fir[25],halo[1089];};
struct C{float4 box,mean;float2 tile;float lines,W,gain,halo,room,cap,compare,phase,fresh,comp,used,swap,size,pad;float2 strip[3];};
constant float MM=3; // one cell of the glass halo
static float gau(float x,float s){return exp(-.5*x*x/(s*s))/(s*2.5066283);}
static float sweep(float x,float s,float d){float2 u=float2(x+d/2,x-d/2)/s,z=sign(u)*sqrt(1-exp(-.63662*u*u));return .5*(z.x-z.y);} // the beam moves on while a sample lasts
static float3 row(R o,int x,uint l){x=clamp(x,0,1023);float3 c=0;for(uint j=0;j<4;j++)c+=o.read(uint2(x,l*4+j)).rgb;return c/4;}
static float turn(int x,uint l,constant C&c){return 6.2831853*fract(float(x)/6+fract((float(l)+c.phase)/3));} // color cycle: six samples long, a third further on each line
kernel void crt_encode(R o[[texture(0)]],W w[[texture(1)]],constant C&c[[buffer(0)]],uint2 g[[thread_position_in_grid]]){
  if(g.y>=uint(c.lines))return; float y=0,i=0,q=0,a=0,b=0,d=0; for(int k=-20;k<=20;k++){float3 v=row(o,int(g.x)+k,g.y);float e=gau(k,.7315),f=gau(k,3.0947),h=gau(k,6.7052);y+=e*dot(v,float3(.299,.587,.114));i+=f*dot(v,float3(.596,-.274,-.322));q+=h*dot(v,float3(.211,-.523,.312));a+=e;b+=f;d+=h;}
  float p=turn(g.x,g.y,c); w.write(float4(y/a+i/b*cos(p)+q/d*sin(p),0,0,0),g);}
kernel void crt_split(R o[[texture(0)]],W w[[texture(1)]],constant C&c[[buffer(0)]],uint2 g[[thread_position_in_grid]]){
  float y=0;for(int k=-3;k<=2;k++)y+=o.read(uint2(clamp(int(g.x)+k,0,1023),g.y)).r/6; w.write(float4(y,o.read(g).r-y,0,0),g);}
// Game picture to beam current
kernel void crt_signal(R o[[texture(0)]],R yc[[texture(1)]],W w[[texture(2)]],constant C&c[[buffer(0)]],constant Tube&t[[buffer(1)]],uint2 g[[thread_position_in_grid]]){
  if(g.y>=uint(c.lines)){w.write(float4(0),g);return;} float3 v=0;
  if(c.comp>.5){float i=0,q=0,a=0,b=0;for(int k=-20;k<=20;k++){int x=clamp(int(g.x)+k,0,1023);float r=yc.read(uint2(x,g.y)).g*2,p=turn(x,g.y,c),e=gau(k,4.0231),f=gau(k,6.7052);i+=e*r*cos(p);q+=f*r*sin(p);a+=e;b+=f;} i/=a;q/=b;float y=yc.read(g).r;v=float3(y+.956*i+.619*q,y-.272*i-.647*q,y-1.106*i+1.703*q);}
  else for(int k=0;k<25;k++)v+=t.fir[k]*row(o,int(g.x)+k-12,g.y);
  v=pow(clamp(v,0.,1.1),t.gamma); if(t.mono)v=dot(v,float3(.299,.587,.114)); w.write(float4(v,1),g);}
// Light still coming from earlier pictures. now is the share given off in the first one
kernel void crt_fade(R i[[texture(0)]],R was[[texture(1)]],W next[[texture(2)]],W light[[texture(3)]],constant C&c[[buffer(0)]],constant Tube&t[[buffer(1)]],uint2 g[[thread_position_in_grid]]){
  float I=i.read(g).r; float4 f(t.fall[0],t.fall[1],t.fall[2],t.fall[3]),b=was.read(g)*f; float2 l=0; for(int k=0;k<2;k++)l[k]=max(t.now[k]*I+dot(b,float4(t.keep[k][0],t.keep[k][1],t.keep[k][2],t.keep[k][3])),0.);
  if(t.mono<2)l.y=0; light.write(float4(l,0,1),g); if(c.fresh>.5)next.write(b+I,g);}
// The whole screen in 3 mm cells, then the ring of light the faceplate sends back
kernel void crt_low(R i[[texture(0)]],W o[[texture(1)]],constant C&c[[buffer(0)]],constant Tube&t[[buffer(1)]],uint2 g[[thread_position_in_grid]]){
  float2 p=(float2(g)+.5)*MM,d(t.w/1024,t.h/224); int2 q=int2(floor(p/d)); float3 a=0; for(int y=-3;y<=3;y++)for(int x=-10;x<=10;x++){int2 k=q+int2(x,y);if(k.x<0||k.y<0||k.x>1023||k.y>=int(c.lines))continue;float2 e=(float2(k)+.5)*d-p;a+=i.read(uint2(k)).rgb*gau(e.x,1.2)*gau(e.y,1.2);} o.write(float4(a*d.x*d.y,1),g);}
kernel void crt_halo(R i[[texture(0)]],W o[[texture(1)]],constant Tube&t[[buffer(1)]],uint2 g[[thread_position_in_grid]]){
  float3 a=0; for(int y=0;y<33;y++)for(int x=0;x<33;x++){int2 k=int2(g)+int2(x,y)-16;if(k.x>=0&&k.y>=0&&k.x<int(i.get_width())&&k.y<int(i.get_height()))a+=i.read(uint2(k)).rgb*t.halo[y*33+x];} o.write(float4(a,1),g);}
// Spreads each line sideways at the size it will be shown, and keeps the average spot size for the step down the screen
kernel void crt_beam(R i[[texture(0)]],W charge[[texture(1)]],W spot[[texture(2)]],constant C&c[[buffer(0)]],constant Tube&t[[buffer(1)]],uint2 g[[thread_position_in_grid]]){
  if(g.y>=uint(c.lines))return; float px=c.box.z/c.W,x=c.box.x+(g.x+.5)*px/3,z=1+t.sag*c.mean.w,d=t.w/1024,H=t.h*c.lines/224,y=(g.y+.5)/c.lines*H-H/2; float3 Q=0,S=1;
  for(int n=0;n<(t.mono?t.mono:3);n++){float u=(x-t.w/2)/z,h=u/(t.w/2);if(!t.mono)u-=(n-1)*t.conv*h*h*h; float fat=1+(t.corner-1)*clamp((u*u+y*y)/(t.w*t.w/4+H*H/4),0.,1.),at=(u+t.w/2)/d-.5; int R0=min(int(ceil(3.6*sqrt(t.spot0*t.spot0+t.spotI*t.spotI*1.1)*fat/d))+1,14),m=int(floor(at+.5)); float q=0,s=0;
    for(int k=m-R0;k<=m+R0;k++){if(k<0||k>1023)continue;float I=i.read(uint2(k,g.y))[n];float v=(t.spot0*t.spot0+t.spotI*t.spotI*min(I,1.2))*fat*fat,w=I*sweep((k-at)*d,sqrt(v+px*px/12),d);q+=w;s+=w*v;} Q[n]=q;S[n]=q>1e-9?sqrt(s/q):t.spot0;}
  charge.write(float4(Q,1),g);spot.write(float4(S,1),g);}
static float3 lit(float2 at,float2 g,uint X,R charge,R spot,S glass,S mask,constant C&c,constant Tube&t){ // light leaving the glass over one pixel's area, g is the size of a pixel
  constexpr sampler rep(coord::normalized,address::repeat,filter::linear,mip_filter::linear); float H=t.h*c.lines/224,p=t.h/224*c.size,z=1+t.sag*c.mean.w,y=(at.y-H/2)/z+H/2; int l=int(floor(y/p-.5)); float3 e=0;
  if(c.size>1){ // larger beams don't follow the game's lines, so they light up the line this pixel is on
    float r=t.h/224,a=(y-g.y/2)/r,b=(y+g.y/2)/r,k=floor(b),w=clamp((b-k)/(b-a),0.,1.); int i=clamp(int(k)-1,0,int(c.lines)-1),j=clamp(int(k),0,int(c.lines)-1);
    float3 Q=mix(charge.read(uint2(X,i)).rgb,charge.read(uint2(X,j)).rgb,w),S=mix(spot.read(uint2(X,i)).rgb,spot.read(uint2(X,j)).rgb,w)*c.size; for(int n=l-1;n<=l+2;n++)for(int m=0;m<3;m++)e[m]+=Q[m]*sweep(y-(n+.5)*p,S[m],g.y);}
  else  for(int k=l-2;k<=l+3;k++){if(k<0||k>=int(c.lines))continue;float3 s=spot.read(uint2(X,k)).rgb,q;for(int n=0;n<3;n++)q[n]=sweep(y-(k+.5)*p,s[n],g.y);e+=charge.read(uint2(X,k)).rgb*q;} e*=p/(g.y*z*z);
  if(t.kind&&c.tile.x>0){float3 m=0;for(int k=0;k<4;k++)m+=mask.sample(rep,(at+float2((k-1.5)*g.x/4,0))/c.tile,gradient2d(float2(g.x/4,0)/c.tile,float2(0,g.y*.7)/c.tile)).rgb;e*=m/4;}
  if(t.kind)for(int k=0;k<2;k++){float s=sqrt(.0004+g.y*g.y/12),d=at.y-t.wire[k];e*=1-.47*.02/s*exp(-.5*d*d/(s*s));}
  e+=glass.sample(lin,at/MM/float2(glass.get_width(),glass.get_height())).rgb*c.halo+c.mean.rgb*t.veil;
  float3 L(dot(e,float3(t.M[0],t.M[1],t.M[2])),dot(e,float3(t.M[3],t.M[4],t.M[5])),dot(e,float3(t.M[6],t.M[7],t.M[8]))); L=L*c.gain+c.room*t.T*.6*.25;
  float Y=dot(L,float3(.2126,.7152,.0722)),lo=min3(L.r,L.g,L.b);if(lo<0)L=Y+(L-Y)*(Y/max(Y-lo,1e-9)); return max(L,0.);} // colors this display cannot show move toward gray
// What the tube filter for the Pocket core sends, 800 pixels wide. The same whole numbers as the core, so every pixel is the same
struct PT{int mode,bright,size,stripes,lines;};
kernel void crt_pocket(R o[[texture(0)]],W w[[texture(1)]],constant PT&c[[buffer(0)]],constant ushort*beam[[buffer(1)]],constant uchar*srgb[[buffer(2)]],uint2 g[[thread_position_in_grid]]){
  int N=c.lines,r=g.y,x=g.x; if(r>=(N>224?656:612)){w.write(float4(0,0,0,1),g);return;} int p=128*r-111+350,l=p/350-1,f=p%350,a=x*16/25,q=clamp(x*16%25-9,0,16),step=c.size==0?192:c.size==1?128:96,near=((2*r+1)*step+525)%1050;
  auto At=[&](int k,int y){return y<0||y>=N?int3(0):int3(o.read(uint2(min(k,511)*2,y*4)).rgb*255+.5);};
  auto Row=[&](int y){return (At(a,y)*(16-q)+At(a+1,y)*q+8)>>4;}; int3 A=Row(l),B=Row(l+1); if(c.size){int z=clamp((f-111)>>3,0,16);A=B=(A*(16-z)+B*z+8)>>4;}
  auto Light=[&](int v,int d){int k=((c.mode-1)*128+((d*499)>>12))*32+(v>>3),y=beam[k],b=v>7?beam[k-1]:0;return b+(((y-b)*((v&7)+1))>>3);};
  int3 s; for(int n=0;n<3;n++){int v=Light(A[n],near)+Light(B[n],1050-near); if(c.stripes)v=x%3==n?2*v+(v>>2):v-(v>>2); if(c.bright)v+=v>>1; s[n]=v;}
  int3 L=c.mode==1?int3(242*s.r+13*s.g+s.b,8*s.r+248*s.g,257*s.b-s.g):int3(202*s.r+13*s.g+s.b,7*s.r+252*s.g,344*s.b-s.g); L=clamp(L>>8,0,4095);
  float3 v; for(int n=0;n<3;n++)v[n]=srgb[L[n]<256?L[n]:(L[n]>>3)+224]/255.; w.write(float4(v,1),g);}
fragment float4 crt_show(V v[[stage_in]],R charge[[texture(0)]],R spot[[texture(1)]],S glass[[texture(2)]],S mask[[texture(3)]],S src[[texture(4)]],constant C&c[[buffer(0)]],constant Tube&t[[buffer(1)]]){
  float H=t.h*c.lines/224; float2 at=c.box.xy+v.uv*c.box.zw,g(c.box.z/c.W,fwidth(at.y)); uint X=min(uint(v.uv.x*c.W),uint(c.W)-1);
  if(c.compare>0&&abs(v.uv.x-c.compare)<.0012)return float4(1);
  if((v.uv.x<c.compare)!=(c.swap>.5)){float2 z(src.get_width(),src.get_height()),w=at/float2(t.w,H)*float2(1,c.used)*z,f=fwidth(w); if(c.pad>.5&&all(f>1))return float4(shrink(src,w,f,c.used*z.y),1); float2 s=floor(w)+clamp(fract(w)/f,0.,.5)+clamp((fract(w)-1)/f+.5,0.,.5);return float4(src.sample(lin,mix(w,s,step(f,1))/z).rgb,1);}
  float3 L; if(all(c.strip[0]==c.strip[2]))L=lit(at,g,X*3+1,charge,spot,glass,mask,c,t); // each strip of a pixel shows the light that falls where that strip is
  else for(int n=0;n<3;n++)L[n]=lit(at+c.strip[n]*g,g,uint(int(X*3+1)+int(round(c.strip[n].x*3))),charge,spot,glass,mask,c,t)[n];
  float m=max3(L.r,L.g,L.b),K=c.cap-.3;if(m>K)L*=(K+.3*(1-exp(-(m-K)/.3)))/m;
  return float4(select(1.055*pow(max(L,1e-9),1/2.4)-.055,12.92*L,L<=.0031308),1);}
