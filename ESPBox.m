// ESPBox.m — 敌人方框（直接调用 1.5.1 已验证的生成函数地址）
#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#include <mach-o/dyld.h>
#include <string.h>
#include <math.h>
#include <stdio.h>
#include <stdarg.h>
#include "ESPBox.h"

#define A_DOMAIN_GET       0x0f1c618UL
#define A_ASM_OPEN         0x0f1c61cUL
#define A_ASM_IMAGE        0x0f1c59cUL
#define A_CLASS_FROM_NAME  0x0f1c5c0UL
#define A_CLASS_GET_TYPE   0x0f1c600UL
#define A_TYPE_GET_OBJ     0x0f1c764UL
#define A_ARRAY_LEN        0x0f1c588UL
#define A_CAM_MAIN         0x2ebb6b8UL
#define A_W2S_INJ          0x2ebb3a0UL
#define A_FIND_OBJS        0x2ef7c38UL
#define A_GET_TRANSFORM    0x2ef2860UL
#define A_GET_POS_INJ      0x2efd0d8UL
#define A_SKEL_GET_BODY    0x14f60acUL
#define A_IMG_CLASS_COUNT  0x0f1c8d0UL
#define A_IMG_CLASS        0x0f1c8e8UL
#define A_CLASS_NAME       0x0f1c5d4UL
#define A_CLASS_NS         0x0f1c5d8UL
#define A_ROT_INJ          0x2efd678UL
#define A_FOV              0x2eb9f1cUL
#define A_L2W_INJ          0x2efdc30UL
#define A_PROJ_INJ         0x2ebb118UL

static int pos_of(void *tr, float *out);
static uintptr_t gBase;
static void *typeObj;
static UIView *gOverlay;
static CADisplayLink *gLink;
static int gInited;

static void lg(NSString *f, ...) {
    va_list a; va_start(a, f);
    NSString *msg = [[NSString alloc] initWithFormat:f arguments:a];
    va_end(a);
    NSString *line = [NSString stringWithFormat:@"[ESP] %@\n", msg];
    NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/esp_log.txt"];
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
    if (!fh) { [[NSData data] writeToFile:path atomically:YES]; fh = [NSFileHandle fileHandleForWritingAtPath:path]; }
    if (fh) {
        [fh seekToEndOfFile];
        [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        [fh closeFile];
    }
}

static uintptr_t unity_base(void) {
    if (gBase) return gBase;
    uint32_t n = _dyld_image_count();
    for (uint32_t i = 0; i < n; i++) {
        const char *nm = _dyld_get_image_name(i);
        if (!nm || !strstr(nm, "UnityFramework")) continue;
        gBase = (uintptr_t)_dyld_get_image_header(i);
        lg(@"base=0x%lx", (unsigned long)gBase);
        return gBase;
    }
    return 0;
}

static void *api(uintptr_t off) { return (void *)(gBase + off); }

static int init_once(void) {
    if (gInited) return 1;
    if (!unity_base()) { lg(@"no UnityFramework"); return 0; }
    void *domain = ((void *(*)(void))api(A_DOMAIN_GET))();
    if (!domain) { lg(@"domain=0"); return 0; }
    void *asm_ = ((void *(*)(void *, const char *))api(A_ASM_OPEN))(domain, "Assembly-CSharp");
    if (!asm_) { lg(@"assembly=0"); return 0; }
    void *img = ((void *(*)(void *))api(A_ASM_IMAGE))(asm_);
    if (!img) { lg(@"image=0"); return 0; }
    void *k = ((void *(*)(void *, const char *, const char *))api(A_CLASS_FROM_NAME))(img, "", "PlayerSkeleton");
    if (!k) {
        // 按类名枚举镜像，绕开命名空间
        size_t kc = ((size_t (*)(void *))api(A_IMG_CLASS_COUNT))(img);
        const char *(*nm_of)(void *) = (const char *(*)(void *))api(A_CLASS_NAME);
        const char *(*ns_of)(void *) = (const char *(*)(void *))api(A_CLASS_NS);
        for (size_t i = 0; i < kc; i++) {
            void *c = ((void *(*)(void *, size_t))api(A_IMG_CLASS))(img, i);
            if (!c) continue;
            const char *cn = nm_of(c);
            if (cn && strcmp(cn, "PlayerSkeleton") == 0) {
                k = c;
                lg(@"enum 命中 PlayerSkeleton ns=%s", ns_of ? ns_of(c) : "?");
                break;
            }
        }
    }
    if (!k) {
        static time_t last = 0;
        time_t now = time(NULL);
        if (now - last > 2) { last = now; lg(@"class=0（枚举也没找到）"); }
        return 0;
    }
    void *t = ((void *(*)(void *))api(A_CLASS_GET_TYPE))(k);
    typeObj = ((void *(*)(void *))api(A_TYPE_GET_OBJ))(t);
    gInited = 1;
    lg(@"class=%p type=%p", k, typeObj);
    return typeObj ? 1 : 0;
}

static void *cam_main(void) {
    static void *c;
    if (!c) c = ((void *(*)(void *, void *))api(A_CAM_MAIN))(NULL, NULL);
    return c;
}

// 相机基（每帧缓存）
static float camPos[3], camFwd[3], camUp[3], camRight[3], camFocalX, camFocalY;
static int camReady;

static void quat_rot(const float q[4], const float v[3], float out[3]) {
    float x = q[0], y = q[1], z = q[2], w = q[3];
    float ix =  w*v[0] + y*v[2] - z*v[1];
    float iy =  w*v[1] + z*v[0] - x*v[2];
    float iz =  w*v[2] + x*v[1] - y*v[0];
    float iw = -x*v[0] - y*v[1] - z*v[2];
    out[0] = ix*w + iw*-x + iy*-z - iz*-y;
    out[1] = iy*w + iw*-y + iz*-x - ix*-z;
    out[2] = iz*w + iw*-z + ix*-y - iy*-x;
}

static int cam_setup(void *cam, CGFloat W, CGFloat H) {
    if (!cam) return 0;
    void *tr = ((void *(*)(void *, void *))api(A_GET_TRANSFORM))(cam, NULL);
    if (!tr) return 0;
    float m[16] = {0};
    void (*l2w)(void *, float *, void *) = (void (*)(void *, float *, void *))api(A_L2W_INJ);
    l2w(tr, m, NULL);
    // Unity 列主序：右=x 轴(0..2) 上=(4..6) 前=(8..10) 位置=(12..14)
    camRight[0]=m[0]; camRight[1]=m[1]; camRight[2]=m[2];
    camUp[0]=m[4];    camUp[1]=m[5];    camUp[2]=m[6];
    camFwd[0]=m[8];   camFwd[1]=m[9];   camFwd[2]=m[10];
    camPos[0]=m[12];  camPos[1]=m[13];  camPos[2]=m[14];

    float P[16] = {0};
    void (*pj)(void *, float *, void *) = (void (*)(void *, float *, void *))api(A_PROJ_INJ);
    pj(cam, P, NULL);
    float fx = (float)(W * 0.5f) * P[0];
    float fy = (float)(H * 0.5f) * P[5];
    if (!(fx > 5.0f && fx < 4000.0f)) fx = (float)(H * 0.5f) * 1.732f;
    if (!(fy > 5.0f && fy < 4000.0f)) fy = (float)(H * 0.5f) * 1.732f;
    camFocalX = fx; camFocalY = fy;
    camReady = 1;
    static int once = 0;
    if (!once) { once = 1;
        lg(@"cam pos=%.1f,%.1f,%.1f fwd=%.2f,%.2f,%.2f focal=%.1f/%.1f",
           camPos[0], camPos[1], camPos[2], camFwd[0], camFwd[1], camFwd[2], fx, fy);
    }
    return 1;
}

static int project(float x, float y, float z, float *ox, float *oy) {
    if (!camReady) return 0;
    float rel[3] = { x - camPos[0], y - camPos[1], z - camPos[2] };
    float zc = rel[0]*camFwd[0] + rel[1]*camFwd[1] + rel[2]*camFwd[2];
    if (zc < 0.15f) return 0;
    float xc = rel[0]*camRight[0] + rel[1]*camRight[1] + rel[2]*camRight[2];
    float yc = rel[0]*camUp[0] + rel[1]*camUp[1] + rel[2]*camUp[2];
    *ox = xc / zc * camFocalX;
    *oy = yc / zc * camFocalY;
    return 1;
}

static int pos_of(void *tr, float *out) {
    if (!tr) return 0;
    out[0] = out[1] = out[2] = 0;
    void (*gp)(void *, float *, void *) = (void (*)(void *, float *, void *))api(A_GET_POS_INJ);
    gp(tr, out, NULL);
    return 1;
}

@interface ESPView : UIView
@property (nonatomic, strong) NSMutableArray *rects;
@end
@implementation ESPView
- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        self.backgroundColor = UIColor.clearColor;
        self.userInteractionEnabled = NO;
        self.opaque = NO;
        self.rects = [NSMutableArray array];
    }
    return self;
}
- (void)drawRect:(CGRect)r {
    CGContextRef c = UIGraphicsGetCurrentContext(); if (!c) return;
    CGContextSetStrokeColorWithColor(c, [UIColor colorWithRed:0.9 green:0.25 blue:0.25 alpha:1].CGColor);
    CGContextSetLineWidth(c, 1.2f);
    for (NSValue *v in self.rects) CGContextStrokeRect(c, [v CGRectValue]);
}
@end

@interface ESPTicker : NSObject
@end
@implementation ESPTicker
- (void)tick:(CADisplayLink *)l { extern void ESPTick(void); ESPTick(); }
@end

void ESPTick(void) {
    if (!gOverlay) return;
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSDictionary *st = [ud objectForKey:@"valentinoState"];
    NSDictionary *checks = [st isKindOfClass:[NSDictionary class]] ? st[@"checks"] : nil;
    int on = 1;
    if ([checks isKindOfClass:[NSDictionary class]]) {
        id a = checks[@"vis_enemy_enabled"], b = checks[@"vis_enemy_bbox"];
        on = (a && [a boolValue] && b && [b boolValue]) ? 1 : 0;
    }
    ESPView *v = (ESPView *)gOverlay;
    if (!on) { if (v.rects.count) { v.rects = [NSMutableArray array]; [v setNeedsDisplay]; } return; }
    if (!init_once()) return;
    void *cam = cam_main();
    if (!cam) return;
    camReady = 0;
    cam_setup(cam, gOverlay.bounds.size.width, gOverlay.bounds.size.height);

    lg(@"before FindObjectsOfType");
    void *arr = ((void *(*)(void *, void *))api(A_FIND_OBJS))(typeObj, NULL);
    lg(@"after FindObjectsOfType arr=%p", arr);
    if (!arr) return;
    size_t n = ((size_t (*)(void *))api(A_ARRAY_LEN))(arr);
    if (!n) return;
    if (n > 16) n = 16;
    void **el = (void **)((uint8_t *)arr + 0x20);

    CGFloat W = gOverlay.bounds.size.width, H = gOverlay.bounds.size.height;
    CGFloat sc = [UIScreen mainScreen].scale ?: 2.0f;
    NSMutableArray *rects = [NSMutableArray array];
    for (size_t i = 0; i < n; i++) {
        void *sk = el[i]; if (!sk) continue;
        if (i < 2) lg(@"iter%zu sk=%p", i, sk);
        void *body = ((void *(*)(void *, void *))api(A_SKEL_GET_BODY))(sk, NULL);
        if (i < 2) lg(@"iter%zu body=%p", i, body);
        if (!body) continue;
        void *tr = ((void *(*)(void *, void *))api(A_GET_TRANSFORM))(body, NULL);
        if (i < 2) lg(@"iter%zu tr=%p", i, tr);
        if (!tr) continue;
        float fp[3]; if (!pos_of(tr, fp)) continue;
        if (i < 2) lg(@"iter%zu pos=%.2f,%.2f,%.2f", i, fp[0], fp[1], fp[2]);
        float hx, hy, fx, fy;
        if (!project(fp[0], fp[1], fp[2], &fx, &fy)) continue;
        if (!project(fp[0], fp[1] + 1.75f, fp[2], &hx, &hy)) continue;
        CGFloat sxf = W * 0.5f + fx / sc, syf = H * 0.5f - fy / sc;
        CGFloat sxh = W * 0.5f + hx / sc, syh = H * 0.5f - hy / sc;
        if (sxf < -W || sxf > W * 2 || syf < -H || syf > H * 2) continue;
        CGFloat hgt = syf - syh; if (hgt < 8) continue;
        CGFloat wid = hgt * 0.5f;
        [rects addObject:[NSValue valueWithCGRect:CGRectMake(sxh - wid * 0.5f, syh, wid, hgt)]];
    }
    v.rects = rects;
    [v setNeedsDisplay];
    static int frame = 0;
    frame++;
    if (frame % 60 == 1) {
        NSString *smp = @"-";
        if (rects.count) smp = NSStringFromCGRect([rects[0] CGRectValue]);
        lg(@"tick: skels=%zu boxes=%lu first=%@ win=%.0fx%.0f lvl=%.0f",
           n, (unsigned long)rects.count, smp,
           gOverlay.window.bounds.size.width, gOverlay.window.bounds.size.height,
           gOverlay.window.windowLevel);
    }
}

void ESPBoxStart(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (gOverlay) return;
        UIWindow *w = nil;
        for (UIWindow *cw in UIApplication.sharedApplication.windows) { if (!cw.hidden) { w = cw; break; } }
        if (!w) w = UIApplication.sharedApplication.keyWindow;
        if (!w) return;
        ESPView *v = [[ESPView alloc] initWithFrame:w.bounds];
        v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [w addSubview:v];
        gOverlay = v;
        gLink = [CADisplayLink displayLinkWithTarget:[[ESPTicker alloc] init] selector:@selector(tick:)];
        [gLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
        gLink.preferredFramesPerSecond = 60;
        lg(@"attached %.0fx%.0f", w.bounds.size.width, w.bounds.size.height);
    });
}
void ESPBoxStop(void) {}
void ESPBoxSetEnabled(int on) { (void)on; }

__attribute__((constructor))
static void esp_ctor(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ ESPBoxStart(); });
}
