#import <Cocoa/Cocoa.h>
#import <MetalKit/MetalKit.h>
#import <simd/simd.h>
typedef struct { const char *key, *section, *label; float min, max, def; const char *options; int pocket; } NeoParam; // pocket: 0 built into a core, 1 an estimate, 2 not as designed
extern const NeoParam kParams[]; extern const int kParamCount; extern float gP[64];
@interface Engine : NSObject <MTKViewDelegate>
@property(nonatomic,readonly) NSString *status, *shaderError, *title;
@property(nonatomic) BOOL paused, fast, stepOne, pocket, against; // against: Pocket mode compares with the full effects, not the original
@property(nonatomic) float compare, volume; @property(nonatomic) CGPoint mouse; @property(nonatomic) int scaleMode;
- (instancetype)initWithResources:(NSString *)dir;
- (BOOL)loadShaders;
- (NSString *)open:(NSString *)rom;            // nil when it worked
- (void)button:(int)b down:(BOOL)d;            // SNES order: Up Down Left Right A B X Y L R Start Select
- (void)pad:(int)mask;
- (void)saveState:(int)slot; - (BOOL)loadState:(int)slot; - (BOOL)hasState:(int)slot; - (void)reset; - (void)close;
- (BOOL)readState:(NSString *)path;
- (void)runFrames:(int)n;                       // as fast as possible, for tests
- (BOOL)render; - (NSData *)png:(BOOL)original;
- (NSData *)screen:(int)w :(int)h box:(simd_float4)box; // the tube's picture, part of the glass in millimeters
- (NSString *)stats; - (void)heroAtMouse; - (NSString *)soundReport;
@end
BOOL neoHasFFmpeg(void); // hq2x, hq4x, and xBR
void neoSet(int i,float v); float neoGet(int i); const NeoParam *neoParam(int i);
