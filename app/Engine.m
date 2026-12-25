#import "Engine.h"
#import "Params.h"
#import "Tubes.h"
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>
#import <simd/simd.h>
#include <mach/mach_time.h>
#include <stdatomic.h>
#include "../core/libretro/libretro.h"
#if __has_include(<libavfilter/avfilter.h>)
#define FFMPEG 1
#include <libavfilter/avfilter.h>
#include <libavfilter/buffersink.h>
#include <libavfilter/buffersrc.h>
#include <libavutil/frame.h>
#endif

enum {
#define X(id,...) p_##id,
PARAMS
#undef X
P_N };
const NeoParam kParams[]={
#define X(id,s,l,a,b,d,o,k) {#id,s,l,a,b,d,o,k},
PARAMS
#undef X
}; const int kParamCount=P_N; float gP[64];

// ---------------------------------------------------------------- Snes9x, with the layer output added in core/gfx.cpp
const uint32_t*NeoLayers(void); const uint16_t*NeoView(int); void NeoHide(int view,int mask);
#define RN (1<<16)
static int16_t ring[RN*2]; static _Atomic uint64_t rw,rr; static BOOL gSound;
static size_t audioIn(const int16_t*p,size_t n){ if(!gSound)return n; uint64_t w=rw; if(w-rr>RN-4096)return n; for(size_t i=0;i<n;i++,w++){ring[(w%RN)*2]=p[i*2];ring[(w%RN)*2+1]=p[i*2+1];} rw=w; return n; }
static int gPeak,gGaps,gHeld,gW,gH; static size_t gStride; static const uint16_t*gPic; static uint8_t*gRam; static NSString*gSaveFile; static NSData*gSaved; static const char*gSaveDir;
static uint16_t gShot[4][512*480]; static uint32_t gLayer[512*480]; static int gViews; // picture, then the Layer Lens views
// Copied the moment a frame is done: after a long DMA retro_run returns with the next frame already half drawn
static void videoIn(const void*d,unsigned w,unsigned h,size_t s){ if(!d)return; gW=w;gH=MIN(h,480);gStride=512;gPic=gShot[0]; const uint16_t*p[4]={d,NeoView(0),NeoView(1),NeoView(2)}; for(int i=0;i<1+gViews;i++)for(int y=0;y<gH;y++)memcpy(gShot[i]+y*512,p[i]+y*512,w*2); for(int y=0;y<gH;y++)memcpy(gLayer+y*512,NeoLayers()+y*512,w*4); }
static void noAudio(int16_t l,int16_t r){} static void poll(void){}
static int16_t padIn(unsigned port,unsigned dev,unsigned i,unsigned id){ static const int8_t B[]={/*B*/5,/*Y*/7,/*Select*/11,/*Start*/10,0,1,2,3,/*A*/4,/*X*/6,/*L*/8,/*R*/9}; return port==0&&dev==RETRO_DEVICE_JOYPAD&&id<12?gHeld>>B[id]&1:0; }
static bool env(unsigned c,void*d){ if(c==RETRO_ENVIRONMENT_SET_PIXEL_FORMAT)return true; if(c==RETRO_ENVIRONMENT_GET_SAVE_DIRECTORY||c==RETRO_ENVIRONMENT_GET_SYSTEM_DIRECTORY){*(const char**)d=gSaveDir;return true;}
  if(c==RETRO_ENVIRONMENT_GET_VARIABLE){ struct retro_variable*v=d; if(!strcmp(v->key,"snes9x_overclock_superfx")){v->value="100";return true;} if(!strcmp(v->key,"snes9x_overscan")){v->value="auto";return true;} } // without these Super FX games stall and 239-line games are cropped
  return false; }
static NSData*saveRam(void){ NSMutableData*d=[NSMutableData new]; for(int t=0;t<2;t++){size_t n=retro_get_memory_size(t);if(n)[d appendBytes:retro_get_memory_data(t) length:n];} return d; } // cartridge save, then its clock
static void storeSave(void){ NSData*d=saveRam(); if(d.length&&![d isEqual:gSaved]&&[d writeToFile:gSaveFile atomically:YES])gSaved=d; }
static NSString*coreOpen(NSString*rom,NSString*save){
  gSaveDir=strdup(save.UTF8String); gSaveFile=[save stringByAppendingFormat:@"/%@.srm",rom.lastPathComponent.stringByDeletingPathExtension];
  retro_set_environment(env);retro_set_video_refresh(videoIn);retro_set_audio_sample(noAudio);retro_set_audio_sample_batch(audioIn);retro_set_input_poll(poll);retro_set_input_state(padIn); retro_init();
  NSData*d=[NSData dataWithContentsOfFile:rom]; struct retro_game_info g={rom.UTF8String,d.bytes,d.length,0}; if(!d.length||!retro_load_game(&g))return @"This game could not be opened.";
  gRam=retro_get_memory_data(RETRO_MEMORY_SYSTEM_RAM); NSData*o=[NSData dataWithContentsOfFile:gSaveFile]; size_t at=0; for(int t=0;t<2;t++){size_t n=retro_get_memory_size(t);if(n&&o.length>=at+n)memcpy(retro_get_memory_data(t),(char*)o.bytes+at,n);at+=n;} gSaved=saveRam(); return nil; }
static NSData*coreState(void){ size_t n=retro_serialize_size(); NSMutableData*d=[NSMutableData dataWithLength:n]; return retro_serialize(d.mutableBytes,n)?d:nil; }

// ---------------------------------------------------------------- published smoothing filters, from the FFmpeg on this Mac
#if FFMPEG
typedef struct{AVFilterGraph*g;AVFilterContext*in,*out;int h,s;}FF;
static BOOL ffOpen(FF*f,const char*name,int h){ if(&avfilter_graph_alloc==NULL)return NO; if(f->g&&f->h==h)return YES; if(f->g)avfilter_graph_free(&f->g); f->g=avfilter_graph_alloc(); f->g->nb_threads=4; char a[200]; snprintf(a,200,"video_size=256x%d:pix_fmt=bgra:time_base=1/60:pixel_aspect=1/1",h); AVFilterContext*m=0,*k=0; char n[16],o[16]="n="; sscanf(name,"%15[^=]=%s",n,o+2);
  if(avfilter_graph_create_filter(&f->in,avfilter_get_by_name("buffer"),"i",a,0,f->g)<0||avfilter_graph_create_filter(&m,avfilter_get_by_name(n),"m",o,0,f->g)<0||avfilter_graph_create_filter(&k,avfilter_get_by_name("format"),"k","pix_fmts=bgra",0,f->g)<0||avfilter_graph_create_filter(&f->out,avfilter_get_by_name("buffersink"),"o",0,0,f->g)<0)return NO;
  avfilter_link(f->in,0,m,0);avfilter_link(m,0,k,0);avfilter_link(k,0,f->out,0); if(avfilter_graph_config(f->g,0)<0)return NO; f->h=h;f->s=atoi(o+2);return YES; }
static AVFrame*ffRun(FF*f,const uint8_t*p,int stride){ AVFrame*a=av_frame_alloc(); a->width=256;a->height=f->h;a->format=AV_PIX_FMT_BGRA; av_frame_get_buffer(a,0); for(int y=0;y<f->h;y++){memcpy(a->data[0]+y*a->linesize[0],p+y*stride,1024);for(int x=0;x<256;x++)a->data[0][y*a->linesize[0]+x*4+3]=255;} AVFrame*b=av_frame_alloc(); if(av_buffersrc_add_frame(f->in,a)<0||av_buffersink_get_frame(f->out,b)<0)av_frame_free(&b); av_frame_free(&a); return b; }
#endif

typedef struct{float t,h;simd_float2 hero,lens;float dark,front,drain,glow,flash,one;simd_float4 amb;simd_float2 scroll,dv,sun;float gate,cut,hires,known,pocket;float p[64];}U;
typedef struct{simd_float4 box,mean;simd_float2 tile;float lines,W,gain,halo,room,cap,compare,phase,fresh,comp,used,swap,size,pad;simd_float2 strip[3];}Crt;
typedef struct{int x0,y0,x1,y1,n,pal,z;}Box; // the drawn pixels of one sprite
typedef struct{float x,y,vx,vy,score;int pal,n,age,gone;}Track; // one character on screen, followed from frame to frame
typedef struct{uint32_t rgb[256*240],lens[256*240];uint8_t tag[256*240];uint32_t raw[512*480];int h,rawH,hires,known;simd_float2 hero,dv,lensAt;float speed;int front,hudOn,cut;float drain,glow,flash;long n;}Frame;

const NeoParam*neoParam(int i){return &kParams[i];}
void neoSet(int i,float v){gP[i]=v;} float neoGet(int i){return gP[i];}

BOOL neoHasFFmpeg(void){
#ifdef FFMPEG
  return &avfilter_graph_alloc!=NULL;
#else
  return NO;
#endif
}
// The light tables of the Pocket core's tube filter: beam on a row by tube, distance, and level, then light to sRGB
static double beamLight(const double*t,double d,double level){ double q=pow(level,2.4),s=sqrt(2*(t[0]*t[0]+t[1]*t[1]*q))/t[2],h=32/175.; return q*(erf((d+h)/s)-erf((d-h)/s))/2; }
static void pocketTables(id<MTLBuffer> __strong*beam,id<MTLBuffer> __strong*srgb,id<MTLDevice> dev){ static const double T[2][3]={{.085,.235,292.6/224},{.165,.45,300/224.}}; static uint16_t b[8192]; static uint8_t s[1024];
  for(int t=0;t<2;t++){double k=0;for(int d=0;d<65;d++)k=fmax(k,beamLight(T[t],d/64.,1)+beamLight(T[t],1-d/64.,1));for(int d=0;d<128;d++)for(int i=0;i<32;i++)b[(t*128+d)*32+i]=fmin(4095,rint(4095*beamLight(T[t],(d+.5)/128,(8*i+7)/255.)/k));}
  for(int i=0;i<1024;i++){double v=(i<256?i:fmin(4095,(i-224)*8+4))/4095;s[i]=fmin(255,rint(255*(v<=.0031308?12.92*v:1.055*pow(v,1/2.4)-.055)));} *beam=[dev newBufferWithBytes:b length:sizeof b options:0]; *srgb=[dev newBufferWithBytes:s length:sizeof s options:0]; }
@implementation Engine{
  NSString*_dir,*_base; BOOL _loaded,_quit; NSThread*_thread; NSLock*_run,*_swap; Frame*_work,*_ready; long _shown; int _input[2];
  simd_float2 _hero,_heroV; uint8_t _prev[256*240]; uint32_t _prevRGB[256*240]; float _near[3],_hudCov; int _frontNow; BOOL _clear; Track _tr8[24]; int _heroT; simd_float2 _pick; Box _box[128]; uint8_t _who[256*240],_z[256*240]; long _count; float _lx,_ly;int _ldx,_ldy; double _emuMs,_gpuMs; double _fps;long _fpsN;double _fpsT;
  int _draws; int _game; int _prevActive,_prevE; int _drain,_drainC,_pulse,_flash;
  id<MTLDevice> _dev; id<MTLCommandQueue> _q; NSMutableDictionary<NSString*,id<MTLComputePipelineState>>*_k; id<MTLRenderPipelineState> _rp; id<MTLTexture> _src,_lens,_tag,_base2,_cls[2],_eq,_eq2,_map,_n[2],_w[2],_mb[2],_v[2],_d[2],_pr[2],_dv,_lit,_hi,_dr,_out,_full,_raw,_b[2],_tr[2],_lt[2]; id<MTLTexture> _drs[3]; int _flip; id<MTLBuffer> _litB,_wt; U _u; simd_float2 _scroll; double _clock;
#if FFMPEG
  FF _ff[3];
#endif
  id<MTLRenderPipelineState> _rpCrt,_rpStill[2]; id<MTLTexture> _body; double _bodyFor; id<MTLTexture> _sig[4],_per[2],_low,_ring,_mask,_wide[2]; int _maskFor; simd_float4 _mean; simd_float2 _tile,_at; id<MTLBuffer> _tubeB,_beamB,_srgbB; id<MTLTexture> _core; double _drawMs;
  BOOL _fine,_have; int _fineH; id<MTLLibrary> _lib;
  AVAudioEngine*_ae; AVAudioSourceNode*_an; double _rate; }
-(instancetype)initWithResources:(NSString*)dir{ self=[super init]; _dir=dir; _run=[NSLock new];_swap=[NSLock new]; _work=calloc(1,sizeof(Frame));_ready=calloc(1,sizeof(Frame)); _volume=.8; _status=@"Open a game to start"; for(int i=0;i<P_N;i++)gP[i]=kParams[i].def; _lx=128;_ly=112;_ldx=_ldy=1;
  _base=[NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/NeoSNES"]; if(getenv("NEO_HOME"))_base=@(getenv("NEO_HOME"));
  _dev=MTLCreateSystemDefaultDevice(); _q=[_dev newCommandQueue]; _k=[NSMutableDictionary new]; [self textures]; [self loadShaders]; return self; }
-(id<MTLTexture>)tex:(int)w :(int)h :(MTLPixelFormat)f{ MTLTextureDescriptor*d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:w height:h mipmapped:NO]; d.usage=MTLTextureUsageShaderRead|MTLTextureUsageShaderWrite; d.storageMode=MTLStorageModeShared; id<MTLTexture> t=[_dev newTextureWithDescriptor:d]; return t; }
-(void)textures{ MTLPixelFormat c=MTLPixelFormatBGRA8Unorm,f=MTLPixelFormatRGBA16Float; _src=[self tex:256:240:c];_lens=[self tex:256:240:c];_tag=[self tex:256:240:MTLPixelFormatR8Uint];_base2=[self tex:256:240:f];_raw=[self tex:512:480:c];_out=[self tex:1024:960:c];_full=[self tex:1024:960:c];_eq=[self tex:64:60:f];_eq2=[self tex:64:60:f];_map=[self tex:64:60:f];_dv=[self tex:128:120:MTLPixelFormatR16Float];
  for(int i=0;i<2;i++){_cls[i]=[self tex:256:240:MTLPixelFormatRGBA8Unorm];_n[i]=[self tex:64:60:f];_w[i]=[self tex:64:60:f];_mb[i]=[self tex:64:60:f];_v[i]=[self tex:128:120:MTLPixelFormatRG16Float];_d[i]=[self tex:128:120:MTLPixelFormatR16Float];_pr[i]=[self tex:128:120:MTLPixelFormatR16Float];_b[i]=[self tex:128:120:f];_tr[i]=[self tex:256:240:f];_lt[i]=[self tex:256:240:f];}
  _core=[self tex:800:656:c]; pocketTables(&_beamB,&_srgbB,_dev);
  for(int i=0;i<4;i++)_sig[i]=[self tex:1024:240:f]; for(int i=0;i<2;i++)_per[i]=[self tex:1024:240:MTLPixelFormatRGBA32Float]; _low=[self tex:144:112:MTLPixelFormatRGBA32Float];_ring=[self tex:144:112:f];
  _litB=[_dev newBufferWithLength:1024*240 options:0]; MTLTextureDescriptor*d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:c width:256 height:240 mipmapped:NO]; d.usage=3; d.storageMode=MTLStorageModeShared; _lit=[_litB newTextureWithDescriptor:d offset:0 bytesPerRow:1024];
  d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:c width:1024 height:960 mipmapped:NO]; d.textureType=MTLTextureType2DArray; d.arrayLength=6; d.usage=MTLTextureUsageShaderRead|MTLTextureUsageShaderWrite|MTLTextureUsagePixelFormatView; d.storageMode=MTLStorageModeShared; _hi=[_dev newTextureWithDescriptor:d];
  d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:256 height:240 mipmapped:NO]; d.textureType=MTLTextureType2DArray; d.arrayLength=3; d.usage=MTLTextureUsageShaderRead|MTLTextureUsageShaderWrite|MTLTextureUsagePixelFormatView; d.storageMode=MTLStorageModeShared; _dr=[_dev newTextureWithDescriptor:d]; for(int i=0;i<3;i++)_drs[i]=[_dr newTextureViewWithPixelFormat:f textureType:MTLTextureType2D levels:NSMakeRange(0,1) slices:NSMakeRange(i,1)];
  float*W=malloc(8*16*25*4),*w=W; const float DX[8]={1,2,1,1,0,-1,-1,-2},DY[8]={0,1,1,2,1,2,1,1}; for(int q=0;q<8;q++)for(int t=0;t<16;t++){float l=hypotf(DX[q],DY[q]),ux=DX[q]/l,uy=DY[q]/l,fx=(t%4+.5f)/4-.5f,fy=(t/4+.5f)/4-.5f,u=0;for(int j=-2;j<=2;j++)for(int i=-2;i<=2;i++){float a=(i-fx)*ux+(j-fy)*uy,b=(i-fx)*uy-(j-fy)*ux;u+=w[(j+2)*5+i+2]=expf(-a*a/2.88f-b*b/.2888f);}for(int i=0;i<25;i++)w[i]/=u;w+=25;} _wt=[_dev newBufferWithBytes:W length:8*16*25*4 options:0]; free(W); }
-(BOOL)loadShaders{ NSMutableString*s=[NSMutableString new]; for(int i=0;i<P_N;i++)[s appendFormat:@"#define p_%s %d\n",kParams[i].key,i]; [s appendString:@"#line 1\n"]; [s appendString:[NSString stringWithContentsOfFile:[_dir stringByAppendingPathComponent:@"Looks.metal"] encoding:4 error:nil]?:@""];
  NSError*e=nil; id<MTLLibrary> l=[_dev newLibraryWithSource:s options:nil error:&e]; if(!l){_shaderError=e.localizedDescription;return NO;} NSMutableDictionary*k=[NSMutableDictionary new]; for(NSString*n in @[@"prep",@"emitq",@"blur",@"bounce",@"trails",@"fl_move",@"fl_div",@"fl_jac",@"fl_proj",@"compose",@"vote",@"drift",@"finish",@"crt_encode",@"crt_split",@"crt_signal",@"crt_fade",@"crt_low",@"crt_halo",@"crt_beam",@"crt_pocket"]){id p=[_dev newComputePipelineStateWithFunction:[l newFunctionWithName:n] error:&e];if(!p){_shaderError=e.localizedDescription;return NO;}k[n]=p;}
  MTLRenderPipelineDescriptor*d=[MTLRenderPipelineDescriptor new]; d.vertexFunction=[l newFunctionWithName:@"vs"];d.fragmentFunction=[l newFunctionWithName:@"fs"];d.colorAttachments[0].pixelFormat=MTLPixelFormatBGRA8Unorm; id r=[_dev newRenderPipelineStateWithDescriptor:d error:&e]; if(!r){_shaderError=e.localizedDescription;return NO;} d.fragmentFunction=[l newFunctionWithName:@"crt_show"];d.colorAttachments[0].pixelFormat=MTLPixelFormatRGBA16Float; id r2=[_dev newRenderPipelineStateWithDescriptor:d error:&e]; if(!r2){_shaderError=e.localizedDescription;return NO;} d.fragmentFunction=[l newFunctionWithName:@"still"]; _rpStill[1]=[_dev newRenderPipelineStateWithDescriptor:d error:&e]; d.colorAttachments[0].pixelFormat=MTLPixelFormatBGRA8Unorm; _rpStill[0]=[_dev newRenderPipelineStateWithDescriptor:d error:&e]; _k=k;_rp=r;_rpCrt=r2;_shaderError=nil; return YES; }

// ---------------------------------------------------------------- game
-(NSString*)saveDir{return [_base stringByAppendingPathComponent:@"Saves"];}
-(NSString*)statePath:(int)i{return [_base stringByAppendingFormat:@"/States/%@.%d.state",_title,i];}
-(void)close{ _quit=YES; while(_thread&&!_thread.isFinished)usleep(2000); _thread=nil; [_ae stop]; if(_loaded){storeSave();_loaded=NO;} }
-(NSString*)open:(NSString*)rom{ // one game per process: the core keeps global state, so the app restarts itself for another
  NSFileManager*fm=NSFileManager.defaultManager; _title=rom.lastPathComponent.stringByDeletingPathExtension; [fm createDirectoryAtPath:[_base stringByAppendingPathComponent:@"States"] withIntermediateDirectories:YES attributes:nil error:nil]; [fm createDirectoryAtPath:self.saveDir withIntermediateDirectories:YES attributes:nil error:nil];
  NSString*e=coreOpen(rom,self.saveDir); if(e){_status=e;return e;} _loaded=YES;
  NSData*d=[NSData dataWithContentsOfFile:rom options:NSDataReadingMappedIfSafe error:nil]; size_t o=d.length%1024==512?512:0; const char*t=(const char*)d.bytes+o+0x7FC0; if(d.length>o+0x8000)_game=!memcmp(t,"Super Metroid   ",16)?1:!memcmp(t,"THE LEGEND OF ZE",16)?2:!memcmp(t,"MEGAMAN X       ",16)?3:!memcmp(t,"SUPER MARIOWORLD",16)?4:0;
  _status=@"Playing"; [self go]; return nil; }
-(void)start{ if(_thread)return; gSound=YES; [self audio]; _quit=NO; _thread=[[NSThread alloc]initWithTarget:self selector:@selector(loop) object:nil]; _thread.qualityOfService=NSQualityOfServiceUserInteractive; [_thread start]; }
-(void)audio{ struct retro_system_av_info av; retro_get_system_av_info(&av); _rate=av.timing.sample_rate; _ae=[AVAudioEngine new]; double hw=[_ae.outputNode outputFormatForBus:0].sampleRate; if(hw<8000)hw=48000; AVAudioFormat*f=[[AVAudioFormat alloc]initStandardFormatWithSampleRate:hw channels:2]; __unsafe_unretained Engine*me=self; double rate=_rate; __block double pos=0; __block BOOL fill=YES; __block float g=0;
  _an=[[AVAudioSourceNode alloc]initWithFormat:f renderBlock:^OSStatus(BOOL*sil,const AudioTimeStamp*ts,AVAudioFrameCount n,AudioBufferList*o){ float*L=o->mBuffers[0].mData,*R=o->mBuffers[1].mData; uint64_t r=rr; double have=(double)(rw-r); if(fill&&have>rate*.05)fill=NO; double st=rate/hw*(1+fmax(-.006,fmin(.006,(have/rate-.06)*.15))); if(have>rate*.25){r=rw-(uint64_t)(rate*.06);have=rate*.06;}
    for(AVAudioFrameCount i=0;i<n;i++){ float a=0,b=0; if(!fill&&have>3){ uint64_t k=r%RN,j=(r+1)%RN; a=ring[k*2]*(1-pos)+ring[j*2]*pos; b=ring[k*2+1]*(1-pos)+ring[j*2+1]*pos; pos+=st; while(pos>=1){pos--;r++;have--;} if(abs((int)a)>gPeak)gPeak=abs((int)a); } else{ if(!fill)gGaps++; fill=YES; } g+=((fill||me->_fast?0:me->_volume)-g)*.004; L[i]=a/32768*g; R[i]=b/32768*g; } rr=r; return noErr; }];
  [_ae attachNode:_an];[_ae connect:_an to:_ae.mainMixerNode format:f]; [_ae startAndReturnError:nil]; }
-(void)loop{ mach_timebase_info_data_t tb; mach_timebase_info(&tb); double tk=1e9*tb.denom/tb.numer; uint64_t next=mach_absolute_time(); while(!_quit){@autoreleasepool{
    if(_paused&&!_stepOne){usleep(4000);next=mach_absolute_time();continue;} _stepOne=NO; [_run lock]; [self frame]; [_run unlock]; next+=tk/60.0988/(_fast?4:1); uint64_t now=mach_absolute_time(); if(now>next+tk*.1)next=now; else if(next>now)mach_wait_until(next); }} }
-(void)frame{ uint64_t a=clock_gettime_nsec_np(CLOCK_UPTIME_RAW); int h=_input[0]|_input[1]; if((h&3)==3)h&=~3; if((h&12)==12)h&=~12; gHeld=h;
  // Layer Lens: the core draws the frame again with some layers hidden (1 BG1, 2 BG2, 4 BG3, 8 BG4, 16 sprites)
  static const int LM[]={-1,15,16,30,29,27,1}; int w=(int)(gP[p_lens]+.5); BOOL split=w==7; NeoHide(0,split?30:LM[MIN(w,6)]);NeoHide(1,split?29:-1);NeoHide(2,split?15:-1); gViews=split?3:w?1:0;
  retro_run(); if(!gPic)return; if(++_count%120==0)storeSave();
  [self build:split]; double ms=(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)-a)/1e6; _emuMs=_emuMs*.95+ms*.05; double t=a/1e9; _fpsN++; if(t-_fpsT>1){_fps=_fpsN/(t-_fpsT);_fpsT=t;_fpsN=0;} }
static inline uint32_t rgb(uint16_t c){uint32_t r=c>>11,g=c>>5&63,b=c&31;g>>=1;return 0xff000000|(r<<3|r>>2)<<16|(g<<3|g>>2)<<8|(b<<3|b>>2);}
-(void)build:(BOOL)split{ Frame*o=_work; const uint16_t*P=gPic; const uint32_t*L=gLayer; size_t S=gStride; int W=gW,H=MIN(gH>240?gH/2:gH,240),st=gH>240?2:1,wide=W==512; o->h=H;o->hires=0;o->rawH=gH; long n=256*H;
  if(wide)for(int y=0;y<gH&&!o->hires;y++)for(int x=0;x<512;x+=2)if(P[y*S+x]!=P[y*S+x+1]){o->hires=1;break;} if(st==2){int d=0;for(int y=0;y+1<gH;y+=2)for(int x=0;x<W;x+=4)d+=P[y*S+x]!=P[(y+1)*S+x];if(d>200)o->hires=2;}
  if(o->hires==1&&st==2)o->hires=2; if(o->hires)for(int y=0;y<gH;y++)for(int x=0;x<512;x++)o->raw[y*512+x]=rgb(P[y*S+(wide?x:x/2)]);
  int wl=(int)(gP[p_lens]+.5),hud=gP[p_hudspr]>.5||_game==3; static const uint8_t bit[8]={0,1,2,4,8,16,0,0}; memset(o->tag,0,sizeof o->tag); memset(_box,0,sizeof _box); memset(_who,255,sizeof _who); long cov[4]={0},deep[3]={0},open[3]={0},top[3]={0},see[3]={0};
  for(int y=0;y<H;y++)for(int x=0;x<256;x++){ size_t q=y*st*S+(x<<wide); int i=y*256+x; uint32_t t=L[q],a=t&7,b=t>>8&7,g=bit[a]|bit[b]; if(o->hires&&wide){uint32_t z=L[q+1];g|=bit[z&7]|bit[z>>8&7];if(a!=1&&b!=1&&g&1)t=z,a=t&7,b=t>>8&7;}
    if(o->hires){uint32_t c[4]={rgb(P[q]),rgb(P[q+wide]),rgb(P[q+(st-1)*S]),rgb(P[q+(st-1)*S+wide])},m=0xff000000;for(int k=0;k<24;k+=8)m|=((c[0]>>k&255)+(c[1]>>k&255)+(c[2]>>k&255)+(c[3]>>k&255)+2)/4<<k;o->rgb[i]=m;} else o->rgb[i]=rgb(P[q]);
    int k=split?(x>>6)-1:wl?0:-1; o->lens[i]=k<0?o->rgb[i]:rgb(gShot[1+k][q]); o->tag[i]=g; _z[i]=a==1||b==1?0:t>>3&31;
    if(a==1||b==1){ int p=t>>16&127; if(hud&&((x<30&&y<104)||y<20))continue; Box*e=&_box[p]; if(!e->n){e->x0=e->x1=x;e->y0=y;e->pal=t>>24&7;e->z=(a==1?t:t>>8)>>3&31;} e->x0=MIN(e->x0,x);e->x1=MAX(e->x1,x);e->y1=y;e->n++; _who[i]=p; }
    else{ for(int k=1;k<4;k++)cov[k]+=g>>k&1; if(a==2||a==3){deep[a-1]+=t>>3&31;top[a-1]++;see[a-1]+=b>1&&b<6;} for(int k=1;k<3;k++)open[k]+=!(g>>k&1); } }
  // The nearer of the two main layers, by how deep its tiles are drawn, is scenery when it leaves room to see past it
  float f=1.f/n; int near=cov[1]&&(!cov[2]||deep[1]*cov[2]>=deep[2]*cov[1])?1:2,back=3-near; BOOL ok=cov[near]*f>.08&&open[near]*f>.12&&cov[back]+cov[3]>0&&!(cov[back]>cov[near]*1.3f&&cov[near]*f<.25f);
  for(int k=1;k<3;k++)_near[k]=_near[k]*.97f+(ok&&k==near?.03f:0); int other=_frontNow==1?2:1; if(_frontNow&&_near[_frontNow]<.3f)_frontNow=0; if(_near[other]>.7f)_frontNow=other; if(!_frontNow&&_near[2]>.7f)_frontNow=2;
  _hudCov=_hudCov*.97f+(cov[3]>0&&cov[3]*f<.30f?.03f:0); int fr=(int)(gP[p_front]+.5),hd=(int)(gP[p_hud]+.5); o->front=fr==1?0:4|(fr?fr-1:_frontNow);
  int fl=o->front&3; if(fl==1||fl==2)_clear=see[fl]*(_clear?4:2)>top[fl]; else _clear=NO; if(_clear)o->front|=8; // water and mist show another layer through them, so they cast no shadow
  o->hudOn=hd==0?_hudCov>.5f:hd==2;
  [self motion:o]; [self hero:o]; _lx+=_ldx;_ly+=_ldy; if(_lx<=48)_ldx=1;if(_lx>=207)_ldx=-1;if(_ly<=48)_ldy=1;if(_ly>=175)_ldy=-1; o->lensAt=(simd_float2){_lx,_ly}; [self health:o];
  [_swap lock]; if(_ready->n!=_shown){o->dv+=_ready->dv;o->cut|=_ready->cut;} o->n=_ready->n+1; Frame*t=_ready;_ready=o;_work=t; [_swap unlock]; }
// Camera movement from the scenery alone, the nearer layer if there is one
-(void)motion:(Frame*)o{ int H=o->h,only=_frontNow; int best=1<<30,zero=0,bx=0,by=0,cnt=0; static int px[1200],py[1200]; for(int y=30;y<H-26;y+=6)for(int x=26;x<230;x+=5){int i=y*256+x; if(cnt<1200&&!(o->tag[i]&1)&&(!only||o->tag[i]>>only&1)&&(o->rgb[i]!=o->rgb[i-2]||o->rgb[i]!=o->rgb[i-512])){px[cnt]=x;py[cnt++]=y;}}
  #define SAD(dx,dy) ({int s=0;for(int k=0;k<cnt;k++)s+=o->rgb[py[k]*256+px[k]]!=_prevRGB[(py[k]-(dy))*256+px[k]-(dx)];s;})
  if(cnt>40){zero=best=SAD(0,0); if(best>cnt/12){for(int d=-16;d<=16;d++){int s=SAD(d,0);if(s<best){best=s;bx=d;}}for(int d=-12;d<=12;d++){int s=SAD(bx,d);if(s<best){best=s;by=d;}}if(by)for(int d=-16;d<=16;d++){int s=SAD(d,by);if(s<best){best=s;bx=d;}} if(best>zero*.8f)bx=by=0;}} o->cut=cnt>40&&best>cnt*.85f; o->dv=o->cut?(simd_float2){0,0}:(simd_float2){bx,by}; memcpy(_prevRGB,o->rgb,sizeof _prevRGB);
}
// The hero is the character that goes where the player points. Sprites that touch and share a palette are one character
-(void)hero:(Frame*)o{ int H=o->h,nb=0,id[128],root[128]; float cx[128],cy[128]; Box B[128]; simd_float2 was=_hero;
  for(int i=0;i<128;i++){root[i]=i;if(_box[i].n>3)id[nb++]=i;} for(int a=0;a<nb;a++)for(int b=a+1;b<nb;b++){Box*p=&_box[id[a]],*q=&_box[id[b]]; if(p->pal!=q->pal||p->x0>q->x1+4||q->x0>p->x1+4||p->y0>q->y1+4||q->y0>p->y1+4)continue; int u=id[a],v=id[b];while(root[u]!=u)u=root[u];while(root[v]!=v)v=root[v];root[MAX(u,v)]=MIN(u,v);}
  int nc=0,of[128],num[128]; memset(of,255,sizeof of); for(int k=0;k<nb;k++){int i=id[k],u=i;while(root[u]!=u)u=root[u]; if(u==i){num[u]=nc;B[nc++]=_box[i];}else{Box*c=&B[num[u]],*q=&_box[i];c->x0=MIN(c->x0,q->x0);c->x1=MAX(c->x1,q->x1);c->y0=MIN(c->y0,q->y0);c->y1=MAX(c->y1,q->y1);if(q->n>c->n)c->z=q->z;c->n+=q->n;} of[i]=num[u];}
  int own[128],mine[24]; memset(own,255,sizeof own); for(int k=0;k<nc;k++){cx[k]=(B[k].x0+B[k].x1)*.5f;cy[k]=(B[k].y0+B[k].y1)*.5f;}
  int dx=((gHeld>>3)&1)-((gHeld>>2)&1),dy=((gHeld>>1)&1)-(gHeld&1); if(o->cut)for(int t=0;t<24;t++)_tr8[t].gone+=_tr8[t].age>0;
  for(int turn=0;turn<25;turn++){ int t=turn?turn-1:_heroT; mine[t]=turn&&t==_heroT?mine[t]:-1; Track*T=&_tr8[t]; if(!T->age||(turn&&t==_heroT))continue; float best=22*22; int k0=-1; for(int k=0;k<nc;k++)if(own[k]<0&&B[k].pal==T->pal){float x=cx[k]-T->x-T->vx,y=cy[k]-T->y-T->vy,d=x*x+y*y;if(d<best){best=d;k0=k;}}
    if(k0<0){if(++T->gone>40)T->age=0;continue;} own[k0]=t;mine[t]=k0; float vx=cx[k0]-T->x,vy=cy[k0]-T->y,gx=vx-o->dv.x,gy=vy-o->dv.y; T->x=cx[k0];T->y=cy[k0];T->n=B[k0].n;T->gone=0;T->age++;
    T->vx=T->vx*.7f+vx*.3f;T->vy=T->vy*.7f+vy*.3f; if(!o->cut&&fabsf(gx)<9&&fabsf(gy)<9){float s=0; if(dx)s+=gx*dx>.4f?1:gx*dx<-.4f?-1:-.1f;else if(fabsf(gx)>.4f)s-=.4f; if(dy&&gy*dy>.4f)s+=.6f; T->score=fmaxf(-40,fminf(60,T->score*.998f+s));} }
  for(int k=0;k<nc;k++)if(own[k]<0&&B[k].n>20)for(int t=0;t<24;t++)if(!_tr8[t].age){Track*h=&_tr8[_heroT]; float back=(!h->age||h->gone)&&B[k].pal==h->pal&&fabsf(cx[k]-h->x)<50&&fabsf(cy[k]-h->y)<50?fmaxf(h->score,12):0; _tr8[t]=(Track){cx[k],cy[k],0,0,back,B[k].pal,B[k].n,1,0};own[k]=t;mine[t]=k;break;}
  float top=-1e9; int pick=-1; for(int t=0;t<24;t++){Track*T=&_tr8[t];if(!T->age)continue; float v=T->score-hypotf(T->x-128,T->y-H*.55f)*.16f+MIN(T->n,300)/50.f-(T->n<60?6:0)-T->gone*.4f+(t==_heroT?14:0); if(_pick.x&&mine[t]>=0){v=500-hypotf(T->x-_pick.x,T->y-_pick.y);} if(v>top){top=v;pick=t;}}
  if(_pick.x&&pick>=0){for(int t=0;t<24;t++)_tr8[t].score=t==pick?60:fminf(_tr8[t].score,0);_pick=(simd_float2){0,0};}
  // three games say where the hero is themselves
  simd_float2 at={0,0}; if(_game&&_game!=3&&!getenv("NEO_NO_RAM")){uint8_t*m=gRam;
    #define W16(a) (int16_t)(m[a]|m[(a)+1]<<8)
    int X=_game==1?W16(0xaf6)-W16(0x911):_game==2?W16(0x22)-W16(0xe2)+8:W16(0x7e)+8,Y=_game==1?W16(0xafa)-W16(0x915):_game==2?W16(0x20)-W16(0xe8)+12:W16(0x80)+18; if(X>4&&X<252&&Y>4&&Y<H-4){int b=-1;float d=28;for(int t=0;t<24;t++)if(_tr8[t].age&&mine[t]>=0){float z=hypotf(_tr8[t].x-X,_tr8[t].y-Y)-MIN(_tr8[t].n,200)*.05f;if(z<d){d=z;b=t;}} if(b>=0){pick=b;at=(simd_float2){X,Y};}} }
  if(pick>=0)_heroT=pick; int k=pick>=0?mine[pick]:-1; o->known=k>=0; if(at.x)_hero=at; else if(k>=0){simd_float2 p={cx[k],cy[k]};_hero=was.x&&simd_distance(p,was)<24?was+(p-was)*.6f:p;} else if(pick<0){simd_float2 c=was.x?was:(simd_float2){128,H*.55f};_hero=c+((simd_float2){128,H*.55f}-c)*.12f;}
  // what is drawn in front of the hero, unless that is most of the screen
  int z=k>=0?B[k].z:12; long over=0,all=H*256; for(int i=0;i<all;i++)if(_z[i]>z&&o->tag[i]&6)over++; BOOL say=over<all*.45; for(int i=0;i<all;i++){if(say&&_z[i]>z&&o->tag[i]&6)o->tag[i]|=32; if(k>=0&&_who[i]<128&&of[_who[i]]==k)o->tag[i]|=64;}
  simd_float2 v=was.x?_hero-was-o->dv:(simd_float2){0,0}; _heroV=_heroV*.7f+v*.3f; o->speed=o->cut?0:simd_length(_heroV); o->hero=_hero; }
-(void)health:(Frame*)o{ uint8_t*r=gRam; int e=0; BOOL on=NO; if(_game==1){e=r[0x9c2]|r[0x9c3]<<8;on=(r[0x998]>=7&&r[0x998]<=0xb)||r[0x998]==0x2a;} if(_game==2){e=r[0xf36d]*4;on=r[0x10]>=6&&r[0x10]<=0x13&&r[0x10]!=0x12;} if(_game==3){e=(r[0xbcf]&127)*8;on=r[0xd1]==2&&r[0xd3]==4&&!r[0x1f24];} on=on&&gP[p_health]>.5;
  int target=on&&e<96?(96-e)>>3:0; if(!(_drainC++&3)){_drain+=(_drain<target)-(_drain>target);} if((on&&e<33)||_pulse)_pulse=(_pulse+1)&63; if(_flash)_flash--; else if(on&&_prevActive&&e+3<=_prevE)_flash=31; _prevActive=on;_prevE=e; o->drain=_drain;o->glow=_pulse>31?63-_pulse:_pulse;o->flash=_flash; }
-(void)button:(int)b down:(BOOL)d{ if(d)_input[0]|=1<<b; else _input[0]&=~(1<<b); [self go]; }
-(void)pad:(int)m{_input[1]=m;}
-(void)go{ if(_loaded&&!_thread&&!getenv("NEO_HEADLESS"))[self start]; }
-(void)saveState:(int)i{ if(!_loaded)return; [_run lock]; [coreState() writeToFile:[self statePath:i] atomically:YES]; [_run unlock]; _status=[NSString stringWithFormat:@"Saved to slot %d",i]; }
-(BOOL)hasState:(int)i{return _title&&[NSFileManager.defaultManager fileExistsAtPath:[self statePath:i]];}
-(BOOL)loadState:(int)i{ BOOL k=[self readState:[self statePath:i]]; if(k)_status=[NSString stringWithFormat:@"Loaded slot %d",i]; return k; }
-(BOOL)readState:(NSString*)p{ NSData*d=[NSData dataWithContentsOfFile:p]; if(!d||!_loaded)return NO; [_run lock]; BOOL k=retro_unserialize(d.bytes,d.length); _hero=(simd_float2){0,0}; memset(_tr8,0,sizeof _tr8); _heroT=0; [_run unlock]; return k; }
-(void)reset{ if(!_loaded)return; [_run lock]; retro_reset(); [_run unlock]; }
-(void)runFrames:(int)n{for(int i=0;i<n;i++)@autoreleasepool{[self frame];}}

// ---------------------------------------------------------------- picture
-(void)run:(id<MTLComputeCommandEncoder>)e :(NSString*)k :(NSArray*)t :(int)w :(int)h{ [e setComputePipelineState:_k[k]]; for(int i=0;i<t.count;i++)[e setTexture:t[i] atIndex:i]; [e setBytes:&_u length:sizeof _u atIndex:0]; [e dispatchThreads:MTLSizeMake(w,h,1) threadsPerThreadgroup:MTLSizeMake(8,8,1)]; }
-(void)blur:(id<MTLComputeCommandEncoder>)e :(id<MTLTexture>)a :(id<MTLTexture>)tmp :(id<MTLTexture>)b :(float)s{ simd_float4 d={1,0,s,0}; [e setComputePipelineState:_k[@"blur"]]; for(int i=0;i<2;i++){[e setTexture:i?tmp:a atIndex:0];[e setTexture:i?b:tmp atIndex:1];[e setBytes:&d length:16 atIndex:0];[e dispatchThreads:MTLSizeMake([b width],[b height],1) threadsPerThreadgroup:MTLSizeMake(8,8,1)];d=(simd_float4){0,1,s,0};} }
static simd_float4 dayColor(float h){ static const float K[][4]={{0,.30,.36,.66},{4.5,.32,.38,.68},{6.5,1.0,.76,.70},{8.5,1.02,.98,.92},{12,1,1,1},{15.5,1.02,.99,.93},{18,1.10,.74,.50},{19.5,.72,.50,.62},{21.5,.30,.36,.66},{24,.30,.36,.66}}; int i=0; while(i<8&&h>K[i+1][0])i++; float f=(h-K[i][0])/(K[i+1][0]-K[i][0]); f=fmaxf(0,fminf(1,f)); simd_float4 o; for(int c=0;c<3;c++)o[c]=K[i][c+1]*(1-f)+K[i+1][c+1]*f; o[3]=1; return o; }
// What the Pocket core could do: no frame memory, no wide blurs, strengths in eighths, smoothing with its own filter
static void pocketOnly(U*u){ u->pocket=1; for(int i=0;i<P_N;i++){const NeoParam*k=&kParams[i]; if(k->pocket==2)u->p[i]=0; else if(i<=p_sm_sp)u->p[i]=fminf(u->p[i],1); else if(!k->options[0]&&k->max<=2)u->p[i]=roundf(u->p[i]*8)/8;} }
-(BOOL)render{ if(_shaderError&&!_k.count)return NO; [_swap lock]; Frame*f=_ready; if(!f->n||(f->n==_shown&&!_paused)){[_swap unlock];return NO;} BOOL fresh=f->n!=_shown; _shown=f->n; MTLRegion R=MTLRegionMake2D(0,0,256,240); [_src replaceRegion:R mipmapLevel:0 withBytes:f->rgb bytesPerRow:1024];[_lens replaceRegion:R mipmapLevel:0 withBytes:f->lens bytesPerRow:1024];[_tag replaceRegion:R mipmapLevel:0 withBytes:f->tag bytesPerRow:256]; _fine=f->hires; _fineH=f->rawH; if(f->hires)[_raw replaceRegion:MTLRegionMake2D(0,0,512,480) mipmapLevel:0 withBytes:f->raw bytesPerRow:2048];
  U u={0}; simd_float2 hero=f->hero; if(fresh){_clock+=1/60.0988;_scroll+=f->dv;} u.dv=fresh?f->dv:(simd_float2){0,0}; u.cut=f->cut&&fresh; u.h=f->h;u.hires=f->hires;u.known=f->known; u.lens=f->lensAt;u.front=f->front;u.one=f->hudOn?2:1;u.drain=f->drain;u.glow=f->glow;u.flash=f->flash; float sp=f->speed; [_swap unlock];
  u.t=_clock;u.scroll=_scroll; float gt=(sp-2.2f)/1.6f; u.gate=fmaxf(0,fminf(1,gt)); memcpy(u.p,gP,sizeof gP); BOOL both=_pocket&&_against&&_compare>0; if(_pocket&&!both)pocketOnly(&u); if(_game==3)u.p[p_hudspr]=1; if(gP[p_mouse]>.5&&_mouse.x>0)hero=(simd_float2){_mouse.x*256,_mouse.y*u.h}; u.hero=hero;
  float hr=gP[p_hour]; if(gP[p_cycle]>.5)hr=fmod(hr+_clock*24/90,24); simd_float4 day=dayColor(hr),ng={.13,.17,.34,1}; float n=gP[p_night]; u.amb=day*(1-n)+day*ng*n; float l=u.amb.x*.25+u.amb.y*.625+u.amb.z*.125; u.dark=fmaxf(0,fminf(1,(1-l)*1.25f)); float s=fmaxf(-1,fminf(1,(hr-12)/6)); if(hr<6||hr>18.8)s=.35; u.sun=(simd_float2){2+s*9,5-fabsf(s)*1.5f}; int a=_flip,b=!_flip; if(fresh)_flip=b;
  uint64_t t0=clock_gettime_nsec_np(CLOCK_UPTIME_RAW); BOOL ok=[self pass:u to:both?_full:_out fresh:fresh from:a into:b]; if(both){pocketOnly(&u);ok=[self pass:u to:_out fresh:NO from:a into:fresh?b:a]&&ok;} if([self tube]) [self scan:fresh from:fresh?a:b into:b]; if([self coreTube]) [self coreScan]; _have=YES; _gpuMs=_gpuMs*.95+(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)-t0)/1e6*.05; return ok; }
-(BOOL)pass:(U)u to:(id<MTLTexture>)out fresh:(BOOL)fresh from:(int)a into:(int)b{ float*p=u.p; _u=u; id<MTLCommandBuffer> cb=[_q commandBuffer]; id<MTLComputeCommandEncoder> e=[cb computeCommandEncoder];
  [self run:e:@"prep":@[_src,_lens,_tag,_base2,_cls[b]]:256:240]; [self run:e:@"emitq":@[_base2,_cls[b],_w[0],_eq,_map,_eq2]:64:60]; [self blur:e:_eq:_n[1]:_n[0]:2.0]; [self blur:e:_eq:_w[1]:_w[0]:5.5]; [self blur:e:_map:_mb[1]:_mb[0]:1.7];
  if(p[p_gi]>0){[self run:e:@"bounce":@[_eq,_cls[b],_b[0]]:128:120];} if(fresh)[self run:e:@"trails":@[_base2,_cls[b],_tr[a],_lt[a],_tr[b],_lt[b]]:256:240];
  if(p[p_fog]>0&&fresh){[self run:e:@"fl_move":@[_v[a],_d[a],_cls[a],_cls[b],_v[b],_d[b]]:128:120];[self run:e:@"fl_div":@[_v[b],_dv]:128:120];for(int i=0;i<18;i++)[self run:e:@"fl_jac":@[_pr[i&1],_dv,_pr[!(i&1)]]:128:120];[self run:e:@"fl_proj":@[_v[b],_pr[0],_v[a]]:128:120];}
  id bn=_b[0]; if(p[p_gi]>0){[self blur:e:_b[0]:_b[1]:_b[0]:1.0];} [self run:e:@"compose":@[_base2,_cls[b],_n[0],_w[0],_mb[0],_d[fresh?b:a],_lit,bn,_tr[fresh?b:a],_lt[fresh?b:a]]:256:240]; [e endEncoding];
  if(p[p_fog]>0&&fresh){id<MTLBlitCommandEncoder> z=[cb blitCommandEncoder];[z copyFromTexture:_v[a] toTexture:_v[b]];[z copyFromTexture:_eq toTexture:_eq2];[z endEncoding];}else{id<MTLBlitCommandEncoder> z=[cb blitCommandEncoder];[z copyFromTexture:_eq toTexture:_eq2];[z endEncoding];}
  int need=0; for(int i=0;i<3;i++)need|=1<<(int)(p[p_sm_bg+i]+.5); 
#if FFMPEG
  if(need&0x1c){[cb commit];[cb waitUntilCompleted]; static const char*N[]={"hqx=2","hqx=4","xbr=4"}; for(int i=0;i<3;i++)if(need>>(i+2)&1){AVFrame*o=ffOpen(&_ff[i],N[i],u.h)?ffRun(&_ff[i],_litB.contents,1024):0; if(!o){_status=@"hq and xBR need FFmpeg from Homebrew";continue;} const uint8_t*px=o->data[0];int ls=o->linesize[0]; static uint32_t D[1024*960]; if(_ff[i].s==2){for(int y=0;y<u.h*4;y++){const uint32_t*r=(const uint32_t*)(px+(y/2)*ls);for(int x=0;x<1024;x++)D[y*1024+x]=r[x/2];}px=(uint8_t*)D;ls=4096;} [_hi replaceRegion:MTLRegionMake2D(0,0,1024,u.h*4) mipmapLevel:0 slice:i withBytes:px bytesPerRow:ls bytesPerImage:0]; av_frame_free(&o);} cb=[_q commandBuffer]; }
#else
  if(need&0x1c)_status=@"hq and xBR need a build with FFmpeg";
#endif
  e=[cb computeCommandEncoder]; for(int i=0;i<3;i++)if(need>>(i+5)&1){id<MTLTexture> v=[_hi newTextureViewWithPixelFormat:MTLPixelFormatBGRA8Unorm textureType:MTLTextureType2D levels:NSMakeRange(0,1) slices:NSMakeRange(i+3,1)]; [e setBuffer:_wt offset:0 atIndex:1];[e setBytes:&i length:4 atIndex:2];[self run:e:@"vote":@[_lit,v]:1024:960];[self run:e:@"drift":@[_lit,v,_drs[i]]:256:240];}
  [self run:e:@"finish":@[_lit,_cls[b],_hi,_dr,_lit,out,_raw,_src]:1024:960]; [e endEncoding]; [cb commit]; [cb waitUntilCompleted]; if(cb.error)_shaderError=cb.error.localizedDescription; return YES; }
// ---------------------------------------------------------------- the tube
-(const Tube*)tube{ int i=gP[p_scr]+.5f; return i&&(!_pocket||(_against&&_compare>0))?&kTubes[i-1]:NULL; }
// In Pocket mode, the tubes the core's own filter can draw: 1 PVM, 2 TV
-(int)coreTube{ int i=gP[p_scr]+.5f; return !_pocket||i>3?0:i==3?2:i>0; }
-(int)coreRows{ return _u.h>224?656:612; }
-(void)coreScan{ int c[5]={[self coreTube],gP[p_gain]>=1.25f,(int)(gP[p_lsize]+.5f),gP[p_stripe]>1.5f,(int)_u.h}; id<MTLCommandBuffer> cb=[_q commandBuffer]; id<MTLComputeCommandEncoder> e=[cb computeCommandEncoder]; [e setComputePipelineState:_k[@"crt_pocket"]]; [e setTexture:_out atIndex:0]; [e setTexture:_core atIndex:1]; [e setBytes:c length:sizeof c atIndex:0]; [e setBuffer:_beamB offset:0 atIndex:1]; [e setBuffer:_srgbB offset:0 atIndex:2]; [e dispatchThreads:MTLSizeMake(800,656,1) threadsPerThreadgroup:MTLSizeMake(8,8,1)]; [e endEncoding]; [cb commit]; [cb waitUntilCompleted]; }
-(void)run:(id<MTLComputeCommandEncoder>)e :(NSString*)k :(NSArray*)t :(int)w :(int)h crt:(Crt*)c{ [e setComputePipelineState:_k[k]]; for(int i=0;i<t.count;i++)[e setTexture:t[i] atIndex:i]; [e setBytes:c length:sizeof*c atIndex:0]; [e setBuffer:_tubeB offset:0 atIndex:1]; [e dispatchThreads:MTLSizeMake(w,h,1) threadsPerThreadgroup:MTLSizeMake(8,8,1)]; }
static double edge(double d,double half,double e){return .5*(tanh((d+half)/e)-tanh((d-half)/e));}
static double wrap(double x,double p){return x-p*floor(x/p);}
// One repeat of the metal mask, as the share of each gun's beam that reaches its own phosphor, over the average
-(void)maskFor:(const Tube*)t{ _tubeB=[_dev newBufferWithBytes:&t->comp length:sizeof(Tube)-offsetof(Tube,comp) options:0]; for(int i=0;i<2;i++){void*z=calloc(1024*240,16);[_per[i] replaceRegion:MTLRegionMake2D(0,0,1024,240) mipmapLevel:0 withBytes:z bytesPerRow:16384];free(z);} _mean=0;
  const int W=512,H=256; double p=t->pitch,e=p<.4?.018:.035; _tile=t->kind==2?(simd_float2){2*p,t->vp}:t->kind==3?(simd_float2){p,p*sqrt(3)}:(simd_float2){p,p}; float*m=calloc(W*H,16); double sum=0;
  if(t->kind)for(int y=0;y<H;y++)for(int x=0;x<W;x++)for(int c=0;c<3;c++){ double X=(x+.5)/W*_tile.x-(c-1)*p/3,Y=(y+.5)/H*_tile.y,d=wrap(X+p/2,p)-p/2,v; if(t->kind==1)v=edge(d,p*t->slot/2,e); else if(t->kind==2){int n=(int)floor((X+p/2)/p)&1;v=edge(d,p*t->slot/2,e)*edge(wrap(Y+n*t->vp/2,t->vp)-t->vp/2,(t->vp-t->web)/2,e);} else{v=0;for(int q=0;q<2;q++){double a=wrap(X+q*p/2+p/2,p)-p/2,b=wrap(Y+q*_tile.y/2+_tile.y/2,_tile.y)-_tile.y/2;v+=.5*(1-tanh((hypot(a,b)-p*t->slot)/e));}} m[(y*W+x)*4+c]=v;sum+=v/3; }
  sum/=W*H; for(int i=0;i<W*H*4;i++)m[i]/=t->kind?sum:1; MTLTextureDescriptor*d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float width:W height:H mipmapped:YES]; d.pixelFormat=MTLPixelFormatRGBA16Float; _mask=[_dev newTextureWithDescriptor:d]; __fp16*h=malloc(W*H*8); for(int i=0;i<W*H*4;i++)h[i]=m[i]; [_mask replaceRegion:MTLRegionMake2D(0,0,W,H) mipmapLevel:0 withBytes:h bytesPerRow:W*8]; free(m);free(h);
  id<MTLCommandBuffer> cb=[_q commandBuffer]; id<MTLBlitCommandEncoder> b=[cb blitCommandEncoder]; [b generateMipmapsForTexture:_mask]; [b endEncoding]; [cb commit]; }
-(Crt)crt{ const Tube*t=[self tube]; Crt c={0}; c.lines=_u.h; c.gain=gP[p_gain];c.halo=gP[p_halo];c.room=gP[p_room];c.cap=1;c.size=1+.5f*(int)(gP[p_lsize]+.5f);c.tile=fabsf(gP[p_stripe]-1)<.5f?0:_tile*c.size;c.mean=_mean;c.phase=(_shown*262)%3;c.comp=gP[p_cable]<.5?t->comp:gP[p_cable]>1.5; return c; }
-(void)scan:(BOOL)fresh from:(int)a into:(int)b{ const Tube*t=[self tube]; int n=gP[p_scr]+.5f; if(_maskFor!=n){[self maskFor:t];_maskFor=n;} Crt c=[self crt]; c.fresh=fresh;
  id<MTLCommandBuffer> cb=[_q commandBuffer]; id<MTLComputeCommandEncoder> e=[cb computeCommandEncoder]; id<MTLTexture> from=_pocket&&_against&&_compare>0?_full:_out;
  if(c.comp>.5){[self run:e:@"crt_encode":@[from,_sig[0]]:1024:240 crt:&c];[self run:e:@"crt_split":@[_sig[0],_sig[1]]:1024:240 crt:&c];} [self run:e:@"crt_signal":@[from,_sig[1],_sig[2]]:1024:240 crt:&c];
  if(t->mono)[self run:e:@"crt_fade":@[_sig[2],_per[a],_per[b],_sig[3]]:1024:240 crt:&c]; [self run:e:@"crt_low":@[_sig[t->mono?3:2],_low]:144:112 crt:&c]; [self run:e:@"crt_halo":@[_low,_ring]:144:112 crt:&c]; [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
  static simd_float4 L[144*112]; [_low getBytes:L bytesPerRow:144*16 fromRegion:MTLRegionMake2D(0,0,144,112) mipmapLevel:0]; simd_float4 s=0; for(int i=0;i<144*112;i++)s+=L[i]; s*=9/(t->w*t->h*c.lines/224); s.w=t->mono?s.x:(s.x+s.y+s.z)/3; _mean=s; }
// box: the part of the glass to show, in millimeters
-(void)show:(simd_float4)box in:(id<MTLCommandBuffer>)cb pass:(MTLRenderPassDescriptor*)d at:(simd_float4)r wide:(int)W cap:(float)cap compare:(float)cmp panel:(int)panel{ const Tube*t=[self tube]; Crt c=[self crt]; c.box=box; static const simd_float2 P[4][3]={{{0,0},{0,0},{0,0}},{{-1/3.f,0},{0,0},{1/3.f,0}},{{1/3.f,0},{0,0},{-1/3.f,0}},{{-1/3.f,.25},{0,-.25},{1/3.f,.25}}};
  if(panel>=0){ memcpy(c.strip,P[panel],sizeof c.strip); float n=t->pitch*c.size*W/box.z; if(t->kind&&n<8)c.tile*=n<1.5f?0:roundf(n)/n; } // stripes a few pixels wide must be a whole number of pixels, or slow color bands show up
  c.W=W;c.cap=cap;c.compare=cmp;c.swap=_pocket&&cmp>0; c.pad=_scaleMode==4; BOOL core=c.swap&&[self coreTube]; c.used=core?c.lines*175/64/656:_fine&&!c.swap?_fineH/480.f:c.lines/240; if(_wide[0].width!=W*3)for(int i=0;i<2;i++)_wide[i]=[self tex:W*3:240:MTLPixelFormatRGBA16Float];
  id<MTLComputeCommandEncoder> k=[cb computeCommandEncoder]; [self run:k:@"crt_beam":@[_sig[t->mono?3:2],_wide[0],_wide[1]]:W*3:240 crt:&c]; [k endEncoding];
  id<MTLRenderCommandEncoder> e=[cb renderCommandEncoderWithDescriptor:d]; [e setRenderPipelineState:_rpCrt]; [e setVertexBytes:&r length:16 atIndex:0]; NSArray*T=@[_wide[0],_wide[1],_ring,_mask,core?_core:c.swap?_out:_fine?_raw:_src]; for(int i=0;i<5;i++)[e setFragmentTexture:T[i] atIndex:i]; [e setFragmentBytes:&c length:sizeof c atIndex:0]; [e setFragmentBuffer:_tubeB offset:0 atIndex:1]; [e drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4]; [e endEncoding]; }
-(simd_float4)glass{ const Tube*t=[self tube]; float H=t->h*_u.h/224,z=fmaxf(1,gP[p_zoom]); simd_float2 m=_mouse.x>0&&_mouse.x<1&&_mouse.y>0&&_mouse.y<1?(simd_float2){_mouse.x,_mouse.y}:_at.x>0?_at:(simd_float2){.5,.5}; _at=m; return (simd_float4){m.x*t->w*(1-1/z),m.y*H*(1-1/z),t->w/z,H/z}; } // magnified, the mouse moves the view
-(NSData*)screen:(int)w :(int)h box:(simd_float4)box{ if(![self tube])return nil; id<MTLTexture> t; MTLTextureDescriptor*q=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA16Float width:w height:h mipmapped:NO]; q.usage=MTLTextureUsageRenderTarget;q.storageMode=MTLStorageModeShared; t=[_dev newTextureWithDescriptor:q];
  MTLRenderPassDescriptor*d=[MTLRenderPassDescriptor new]; d.colorAttachments[0].texture=t;d.colorAttachments[0].loadAction=MTLLoadActionClear;d.colorAttachments[0].storeAction=MTLStoreActionStore; id<MTLCommandBuffer> cb=[_q commandBuffer]; [self show:box in:cb pass:d at:(simd_float4){-1,-1,1,1} wide:w cap:1 compare:0 panel:getenv("NEO_PANEL")?atoi(getenv("NEO_PANEL")):-1]; [cb commit]; [cb waitUntilCompleted]; _drawMs=(cb.GPUEndTime-cb.GPUStartTime)*1000;
  __fp16*p=malloc(w*h*8); [t getBytes:p bytesPerRow:w*8 fromRegion:MTLRegionMake2D(0,0,w,h) mipmapLevel:0]; NSBitmapImageRep*b=[[NSBitmapImageRep alloc]initWithBitmapDataPlanes:0 pixelsWide:w pixelsHigh:h bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:w*4 bitsPerPixel:32]; uint8_t*o=b.bitmapData; for(int i=0;i<w*h*4;i++)o[i]=fminf(1,fmaxf(0,p[i]))*255+.5f; free(p); return [b representationUsingType:NSBitmapImageFileTypePNG properties:@{}]; }
// how the red, green, and blue parts of a pixel sit. Auto trusts the built-in display only, and only when macOS is not resizing the picture
-(int)panelOf:(NSScreen*)s{ int p=gP[p_strips]+.5f; if(p)return p-1; CGDirectDisplayID d=[s.deviceDescription[@"NSScreenNumber"] unsignedIntValue]; static CGDirectDisplayID was; static int got; static size_t wide; CGDisplayModeRef m=CGDisplayCopyDisplayMode(d); size_t w=m?CGDisplayModeGetPixelWidth(m):0; if(m&&(d!=was||w!=wide)){ was=d;wide=w;got=0;
    if(CGDisplayIsBuiltin(d)&&CGDisplayRotation(d)==0){ NSArray*a=CFBridgingRelease(CGDisplayCopyAllDisplayModes(d,NULL)); for(id q in a){CGDisplayModeRef n=(__bridge CGDisplayModeRef)q; if(CGDisplayModeGetIOFlags(n)&kDisplayModeNativeFlag&&CGDisplayModeGetPixelWidth(n)==w)got=1;} } } if(m)CFRelease(m); return got; }
-(void)mtkView:(MTKView*)v drawableSizeWillChange:(CGSize)s{}
// The Pocket at its real size. art/pocket.webp shows 92 x 153 mm, with the 3.5 inch screen at 12.96, 12.15 mm
static const double kDesk=.16, kPad=6; // brightness behind it, and room for its shadow in mm
static double pixelsPerMM(NSScreen*s){ CGDirectDisplayID d=[s.deviceDescription[@"NSScreenNumber"] unsignedIntValue]; double mm=CGDisplayScreenSize(d).width; return mm>50?s.frame.size.width*s.backingScaleFactor/mm:5*s.backingScaleFactor; }
-(void)bodyAt:(double)k{ if(_body&&_bodyFor==k)return; _bodyFor=k; CGImageSourceRef f=CGImageSourceCreateWithURL((__bridge CFURLRef)[NSBundle.mainBundle URLForResource:@"pocket" withExtension:@"webp"],NULL); if(!f)return; CGImageRef m=CGImageSourceCreateImageAtIndex(f,0,NULL); CFRelease(f); if(!m)return;
  int w=ceil((92+2*kPad)*k),h=ceil((153+2*kPad)*k); NSMutableData*o=[NSMutableData dataWithLength:w*h*4]; CGColorSpaceRef s=CGColorSpaceCreateWithName(kCGColorSpaceSRGB); CGContextRef c=CGBitmapContextCreate(o.mutableBytes,w,h,8,w*4,s,kCGImageAlphaPremultipliedFirst|kCGBitmapByteOrder32Little);
  CGContextSetRGBFillColor(c,kDesk,kDesk,kDesk,1);CGContextFillRect(c,CGRectMake(0,0,w,h)); CGContextSetInterpolationQuality(c,kCGInterpolationHigh); CGContextSetShadow(c,CGSizeMake(0,-1.5*k),3*k); CGContextDrawImage(c,CGRectMake(kPad*k,h-(153+kPad)*k,92*k,153*k),m); CGContextSetShadowWithColor(c,CGSizeZero,0,NULL); CGContextSetRGBFillColor(c,0,0,0,1); CGContextFillRect(c,CGRectMake(round(kPad*k)+round(12.96*k),h-round(kPad*k)-round((12.15+59.47)*k),round(66.08*k),round(59.47*k))); CGContextRelease(c);CGColorSpaceRelease(s);CGImageRelease(m);
  MTLTextureDescriptor*d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:w height:h mipmapped:NO]; _body=[_dev newTextureWithDescriptor:d]; [_body replaceRegion:MTLRegionMake2D(0,0,w,h) mipmapLevel:0 withBytes:o.bytes bytesPerRow:w*4]; }
static simd_float4 clip(CGRect r,float W,float H){ return (simd_float4){r.origin.x/W*2-1,1-(r.origin.y+r.size.height)/H*2,(r.origin.x+r.size.width)/W*2-1,1-r.origin.y/H*2}; }
// Draws the Pocket and returns where the game goes. In a short window its lower part runs off the edge
-(CGRect)body:(MTKView*)v in:(id<MTLCommandBuffer>)cb pass:(MTLRenderPassDescriptor*)d{ double k=pixelsPerMM(v.window.screen),W=v.drawableSize.width,H=v.drawableSize.height; [self bodyAt:k];
  double x=round((W-92*k)/2),y=round((H-153*k)/2); if(y<0)y=round(fmin(0,(H-(2*12.15+59.47)*k)/2));
  d.colorAttachments[0].clearColor=MTLClearColorMake(kDesk,kDesk,kDesk,1); id<MTLRenderCommandEncoder> e=[cb renderCommandEncoderWithDescriptor:d]; if(_body){ simd_float4 r=clip(CGRectMake(x-round(kPad*k),y-round(kPad*k),_body.width,_body.height),W,H); [e setRenderPipelineState:_rpStill[v.colorPixelFormat==MTLPixelFormatRGBA16Float]]; [e setVertexBytes:&r length:16 atIndex:0]; [e setFragmentTexture:_body atIndex:0]; [e drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4]; } [e endEncoding]; d.colorAttachments[0].loadAction=MTLLoadActionLoad;
  double w=round(66.08*k),h=round(w*[self coreRows]/800); return CGRectMake(x+round(12.96*k),y+round((12.15+59.47/2)*k-h/2),w,h); }
-(void)drawInMTKView:(MTKView*)v{ @autoreleasepool{ _draws++; [self go]; [self render]; const Tube*t=[self tube]; BOOL lit=t&&_maskFor==(int)(gP[p_scr]+.5f); MTLPixelFormat pf=t?MTLPixelFormatRGBA16Float:MTLPixelFormatBGRA8Unorm; if(v.colorPixelFormat!=pf){ // a tube needs exact colors and room above white
      CGColorSpaceRef s=CGColorSpaceCreateWithName(t?kCGColorSpaceExtendedSRGB:kCGColorSpaceSRGB); v.colorPixelFormat=pf; v.colorspace=s; ((CAMetalLayer*)v.layer).wantsExtendedDynamicRangeContent=t!=NULL; CFRelease(s); }
    MTLRenderPassDescriptor*d=v.currentRenderPassDescriptor; id<CAMetalDrawable> dr=v.currentDrawable; if(!d||!dr)return; id<MTLCommandBuffer> cb=[_q commandBuffer]; BOOL held=_scaleMode==4&&_have; CGRect hand=CGRectZero; d.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,1); if(held)hand=[self body:v in:cb pass:d];
    if(t){ if(_have&&lit){ float W=v.drawableSize.width,H=v.drawableSize.height,ar=t->w/(t->h*_u.h/224),w=W,y=W/ar; if(y>H){y=H;w=H*ar;} int rows=[self coreRows]; if(_scaleMode==3){y=rows;w=800;} else if([self coreTube]&&y>=rows){y=floorf(y/rows)*rows;w=y*800/rows;} else if(_scaleMode>=1&&y>=_u.h){y=floorf(y/_u.h)*_u.h;w=y*ar;} w=roundf(w);y=roundf(y); _view=CGRectMake((W-w)/2/W,(H-y)/2/H,w/W,y/H); simd_float4 r={-w/W,-y/H,w/W,y/H}; if(held){w=hand.size.width;r=clip(hand,W,H);_view=CGRectMake(hand.origin.x/W,hand.origin.y/H,w/W,hand.size.height/H);} float cap=gP[p_peaks]>.5?v.window.screen.maximumExtendedDynamicRangeColorComponentValue:1;
        [self show:[self glass] in:cb pass:d at:r wide:w cap:fmaxf(1,cap) compare:_compare panel:[self panelOf:v.window.screen]]; } else [[cb renderCommandEncoderWithDescriptor:d] endEncoding]; [cb presentDrawable:dr]; [cb commit]; return; }
    id<MTLRenderCommandEncoder> e=[cb renderCommandEncoderWithDescriptor:d]; if(_have){
    float W=v.drawableSize.width,H=v.drawableSize.height,h=_u.h,ar=256*(_scaleMode==2?1.f:8/7.f)/h,w=W,y=W/ar; if(y>H){y=H;w=H*ar;} int core=[self coreTube],rows=[self coreRows]; if(_scaleMode==3){y=rows;w=800;} else if(core){float k=y/rows;if(k>=1)k=floorf(k);y=k*rows;w=k*800;} else if(_scaleMode>=1){float k=floorf(y/h);if(k>=1){y=k*h;w=y*ar;if(_scaleMode==2)w=k*256;}} simd_float4 r={-w/W,-y/H,w/W,y/H},c={_compare,h/240,0,_fine?_fineH/480.f:h/240}; BOOL full=_pocket&&_against&&_compare>0; if(full)c.w=h/240; if(core){c.y=rows/656.f;if(h>224)c.w=1;} _view=CGRectMake((W-w)/2/W,(H-y)/2/H,w/W,y/H); if(held){r=clip(hand,W,H);c.z=-1;_view=CGRectMake(hand.origin.x/W,hand.origin.y/H,hand.size.width/W,hand.size.height/H);}
    [e setRenderPipelineState:_rp];[e setVertexBytes:&r length:16 atIndex:0];[e setFragmentTexture:core?_core:_out atIndex:0];[e setFragmentTexture:full?_full:_fine?_raw:_src atIndex:1];[e setFragmentBytes:&c length:16 atIndex:0];[e drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4]; } [e endEncoding]; [cb presentDrawable:dr]; [cb commit]; }}
static CGRect _view;
-(void)heroAtMouse{ if(_mouse.x>0&&_mouse.x<1&&_mouse.y>0&&_mouse.y<1){[_run lock];_pick=(simd_float2){_mouse.x*256,_mouse.y*_u.h};[_run unlock];} }
-(void)setMouse:(CGPoint)p{ _mouse=CGPointMake((p.x-_view.origin.x)/_view.size.width,(p.y-_view.origin.y)/_view.size.height); }
-(NSData*)png:(BOOL)orig{ int h=_u.h; if(h<1)return nil; if(!orig&&[self tube])return [self screen:2048:1536*h/224 box:[self glass]]; BOOL core=!orig&&[self coreTube]; id<MTLTexture> t=orig?_src:core?_core:_out; int s=orig?1:4,w=core?800:256*s; h=core?[self coreRows]:h*s; NSBitmapImageRep*b=[[NSBitmapImageRep alloc]initWithBitmapDataPlanes:0 pixelsWide:w pixelsHigh:h bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:w*4 bitsPerPixel:32]; uint8_t*p=b.bitmapData; [t getBytes:p bytesPerRow:w*4 fromRegion:MTLRegionMake2D(0,0,w,h) mipmapLevel:0]; for(int i=0;i<w*h;i++){uint8_t z=p[i*4];p[i*4]=p[i*4+2];p[i*4+2]=z;p[i*4+3]=255;} return [b representationUsingType:NSBitmapImageFileTypePNG properties:@{}]; }
-(NSString*)soundReport{return [NSString stringWithFormat:@"sound peak %d gaps %d buffered %.0f ms",gPeak,gGaps,(double)(rw-rr)/_rate*1000];}
-(NSString*)stats{ return [NSString stringWithFormat:@"%.1f fps   game %.1f ms   picture %.1f ms%@",_fps,_emuMs,_gpuMs,_paused?@"   paused":(_draws?@"":@"   picture not drawn yet")]; }
@end
