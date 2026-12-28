// ESPBox.m — 敌人方框透视（纯反射读取 + 覆盖层绘制）
#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <math.h>
#include <string.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach-o/nlist.h>
#include "ESPBox.h"

typedef void  *(*fn_domain_get)(void);
typedef void **(*fn_domain_asm)(void *, size_t *);
typedef void  *(*fn_asm_image)(void *);
typedef void  *(*fn_class_from_name)(void *, const char *, const char *);
typedef void  *(*fn_obj_class)(void *);
typedef void  *(*fn_class_method)(void *, const char *, int);
typedef void  *(*fn_runtime_invoke)(void *, void *, void **, void **);
typedef void  *(*fn_field)(void *, const char *);
typedef void   (*fn_field_get)(void *, void *, void *);
typedef void  *(*fn_class_type)(void *);
typedef void  *(*fn_type_obj)(void *);
typedef size_t (*fn_arr_len)(void *);
typedef void  *(*fn_field_from_name)(void *, const char *);
typedef size_t (*fn_img_class_count)(void *);
typedef void  *(*fn_img_class)(void *, size_t);
typedef const char *(*fn_class_name)(void *);
typedef const char *(*fn_class_ns)(void *);

static fn_domain_get      d_domain_get;
static fn_domain_asm      d_domain_asm;
static fn_asm_image       d_asm_image;
static fn_class_from_name d_class_from_name;
static fn_obj_class       d_obj_class;
static fn_class_method    d_class_method;
static fn_runtime_invoke  d_invoke;
static fn_field           d_field;
static fn_field_get       d_field_get;
static fn_class_type      d_class_type;
static fn_type_obj        d_type_obj;
static fn_arr_len         d_arr_len;
static fn_field_from_name d_field_from;
static fn_img_class_count d_img_count;
static fn_img_class       d_img_class;
static fn_class_name      d_class_name;
static fn_class_ns        d_class_ns;

static void *gUnity, *cSkeleton, *cCamera, *cObject;
static UIView *gOverlay;
static CADisplayLink *gLink;
static int gEnabled, gBoxKey;

static void lg(NSString *f, ...) {
    va_list a; va_start(a, f);
    NSString *msg = [[NSString alloc] initWithFormat:f arguments:a];
    va_end(a);
    NSString *line = [NSString stringWithFormat:@"[ESP] %@\n", msg];
    NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/esp_log.txt"];
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
    if (!fh) [[NSData data] writeToFile:path atomically:YES];
    fh = [NSFileHandle fileHandleForWritingAtPath:path];
    [fh seekToEndOfFile];
    [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
    [fh closeFile];
    NSLog(@"%@", line);
}


// ---- 符号表直查（1.5.1 的 il2cpp_* 是本地符号，dlsym 看不到）----
static const struct mach_header_64 *gHdr;
static const char *gStrTab;
static const struct nlist_64 *gSymTab;
static uint32_t gSymCount;
static uintptr_t gSlide;

static void symtab_init(void) {
    if (gHdr) return;
    uint32_t n = _dyld_image_count();
    for (uint32_t i = 0; i < n; i++) {
        const char *nm = _dyld_get_image_name(i);
        if (!nm || !strstr(nm, "UnityFramework")) continue;
        const struct mach_header_64 *h = (const struct mach_header_64 *)_dyld_get_image_header(i);
        if (!h) continue;
        gHdr = h;
        const uint8_t *p = (const uint8_t *)(h + 1);
        uintptr_t textVm = 0;
        for (uint32_t c = 0; c < h->ncmds; c++) {
            const struct load_command *lc = (const struct load_command *)p;
            if (lc->cmd == LC_SEGMENT_64) {
                const struct segment_command_64 *seg = (const struct segment_command_64 *)lc;
                if (strcmp(seg->segname, "__TEXT") == 0) textVm = seg->vmaddr;
            } else if (lc->cmd == LC_SYMTAB) {
                const struct symtab_command *st = (const struct symtab_command *)lc;
                gSymTab = (const struct nlist_64 *)((const uint8_t *)h + st->symoff);
                gStrTab = (const char *)h + st->stroff;
                gSymCount = st->nsyms;
            }
            p += lc->cmdsize;
        }
        gSlide = (uintptr_t)h - textVm;
        lg(@"symtab: syms=%u slide=0x%lx", gSymCount, (unsigned long)gSlide);
        return;
    }
}

static uintptr_t sym_lookup(const char *name) {
    symtab_init();
    if (!gSymTab) return 0;
    char want[160];
    snprintf(want, sizeof(want), "_%s", name);
    for (uint32_t i = 0; i < gSymCount; i++) {
        uint32_t strx = gSymTab[i].n_un.n_strx;
        if (!strx) continue;
        const char *nm = gStrTab + strx;
        if (strcmp(nm, want) == 0) return (uintptr_t)(gSymTab[i].n_value + gSlide);
    }
    return 0;
}

static void *unity_handle(void) {
    // 已经在进程里，直接按 dyld 镜像路径 dlopen（按名字 dlopen 会失败）
    uint32_t n = _dyld_image_count();
    for (uint32_t i = 0; i < n; i++) {
        const char *name = _dyld_get_image_name(i);
        if (!name) continue;
        if (!strstr(name, "UnityFramework")) continue;
        void *h = dlopen(name, RTLD_LAZY | RTLD_NOLOAD);
        if (!h) h = dlopen(name, RTLD_LAZY);
        if (h) { lg(@"unity image: %s", name); return h; }
    }
    return NULL;
}

static void bind_once(void) {
    if (gUnity) return;
    gUnity = unity_handle();
    if (!gUnity) {
        static int tries = 0;
        if (++tries % 20 == 1) lg(@"未找到 UnityFramework 镜像（第 %d 次）", tries);
        return;
    }
#define B(x,y) y = (typeof(y))dlsym(gUnity, x)
    B("il2cpp_domain_get", d_domain_get);
    B("il2cpp_domain_get_assemblies", d_domain_asm);
    B("il2cpp_assembly_get_image", d_asm_image);
    B("il2cpp_class_from_name", d_class_from_name);
    B("il2cpp_object_get_class", d_obj_class);
    B("il2cpp_class_get_method_from_name", d_class_method);
    B("il2cpp_runtime_invoke", d_invoke);
    B("il2cpp_class_get_field_from_name", d_field_from);
    B("il2cpp_image_get_class_count", d_img_count);
    B("il2cpp_image_get_class", d_img_class);
    B("il2cpp_class_get_name", d_class_name);
    B("il2cpp_class_get_namespace", d_class_ns);
    B("il2cpp_field_get_value", d_field_get);
    B("il2cpp_class_get_type", d_class_type);
    B("il2cpp_type_get_object", d_type_obj);
    B("il2cpp_array_length", d_arr_len);
#undef B
    // 本地符号兜底
    if (!d_domain_get)      d_domain_get      = (fn_domain_get)sym_lookup("il2cpp_domain_get");
    if (!d_domain_asm)      d_domain_asm      = (fn_domain_asm)sym_lookup("il2cpp_domain_get_assemblies");
    if (!d_asm_image)       d_asm_image       = (fn_asm_image)sym_lookup("il2cpp_assembly_get_image");
    if (!d_class_from_name) d_class_from_name = (fn_class_from_name)sym_lookup("il2cpp_class_from_name");
    if (!d_obj_class)       d_obj_class       = (fn_obj_class)sym_lookup("il2cpp_object_get_class");
    if (!d_class_method)    d_class_method    = (fn_class_method)sym_lookup("il2cpp_class_get_method_from_name");
    if (!d_invoke)          d_invoke          = (fn_runtime_invoke)sym_lookup("il2cpp_runtime_invoke");
    if (!d_field_from)      d_field_from      = (fn_field_from_name)sym_lookup("il2cpp_class_get_field_from_name");
    if (!d_field_get)       d_field_get       = (fn_field_get)sym_lookup("il2cpp_field_get_value");
    if (!d_class_type)      d_class_type      = (fn_class_type)sym_lookup("il2cpp_class_get_type");
    if (!d_type_obj)        d_type_obj        = (fn_type_obj)sym_lookup("il2cpp_type_get_object");
    if (!d_arr_len)         d_arr_len         = (fn_arr_len)sym_lookup("il2cpp_array_length");
    if (!d_img_count)       d_img_count       = (fn_img_class_count)sym_lookup("il2cpp_image_get_class_count");
    if (!d_img_class)       d_img_class       = (fn_img_class)sym_lookup("il2cpp_image_get_class");
    if (!d_class_name)      d_class_name      = (fn_class_name)sym_lookup("il2cpp_class_get_name");
    if (!d_class_ns)        d_class_ns        = (fn_class_ns)sym_lookup("il2cpp_class_get_namespace");
    lg(@"sym: domain=%p asms=%p cls=%p invoke=%p field=%p arrlen=%p",
       d_domain_get, d_domain_asm, d_class_from_name, d_invoke, d_field, d_arr_len);
}

static void *class_named(const char *name) {
    if (!d_domain_get || !d_domain_asm || !d_class_from_name) return NULL;
    void *dom = d_domain_get(); if (!dom) return NULL;
    size_t n = 0; void **asms = d_domain_asm(dom, &n);
    if (!asms) return NULL;
    static const char *nss[] = { "", "ScarletWork.Game", "ScarletWork.Game.Net",
                                 "ScarletWork.Game.Grenades", "ScarletWork", "UnityEngine" };
    for (size_t i = 0; i < n; i++) {
        void *img = d_asm_image(asms[i]); if (!img) continue;
        for (int j = 0; j < 6; j++) {
            void *k = d_class_from_name(img, nss[j], name);
            if (k) return k;
        }
    }
    // 兜底：直接遍历镜像里的类，比较名字（不管命名空间）
    if (d_img_count && d_img_class && d_class_name) {
        for (size_t i = 0; i < n; i++) {
            void *img = d_asm_image(asms[i]); if (!img) continue;
            size_t kc = d_img_count(img);
            for (size_t c = 0; c < kc; c++) {
                void *k = d_img_class(img, c); if (!k) continue;
                const char *cn = d_class_name(k);
                if (cn && strcmp(cn, name) == 0) {
                    lg(@"class %s 命中（枚举）ns=%s", name,
                       d_class_ns ? d_class_ns(k) : "?");
                    return k;
                }
            }
        }
    }
    static int once = 0;
    if (!once) { once = 1; lg(@"class 未找到: %s（asm=%zu）", name, n); }
    return NULL;
}

static void *inst_field(void *inst, void *cls, const char *name) {
    if (!inst || !cls || !d_field_from || !d_field_get) return NULL;
    void *f = d_field_from(cls, name); if (!f) return NULL;
    void *v = NULL; d_field_get(inst, f, &v); return v;
}

static void *tr_of(void *obj) {
    if (!obj || !d_obj_class || !d_class_method) return obj;
    void *k = d_obj_class(obj);
    void *m = d_class_method(k, "get_transform", 0);
    if (!m) return obj;
    void *exc = NULL;
    void *t = d_invoke(m, obj, NULL, &exc);
    return (exc || !t) ? obj : t;
}

static int vec_of(void *obj, float out[3]) {
    if (!obj || !d_obj_class || !d_class_method || !d_invoke) return 0;
    obj = tr_of(obj);
    void *k = d_obj_class(obj);
    void *m = d_class_method(k, "get_position_Injected", 1);
    if (!m) return 0;
    out[0] = out[1] = out[2] = 0;
    void *args[1] = { out };
    void *exc = NULL;
    d_invoke(m, obj, args, &exc);
    return exc ? 0 : (fabsf(out[0]) + fabsf(out[1]) + fabsf(out[2]) > 0.001f);
}

static int project(void *cam, void *w2s, float p[3], float out[2]) {
    void *args[1] = { p };
    void *exc = NULL;
    void *r = d_invoke(w2s, cam, args, &exc);
    if (exc || !r) return 0;
    float *v = (float *)r;
    if (v[2] < 0.1f) return 0;
    CGFloat sc = [UIScreen mainScreen].scale ?: 2.0f;
    (void)sc;
    out[0] = v[0] / sc; out[1] = v[1] / sc;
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
    CGContextSetStrokeColorWithColor(c, [UIColor colorWithRed:0.9f green:0.25f blue:0.25f alpha:1].CGColor);
    CGContextSetLineWidth(c, 1.2f);
    for (NSValue *v in self.rects) CGContextStrokeRect(c, [v CGRectValue]);
}
@end

@interface ESPTicker : NSObject
@end
@implementation ESPTicker
- (void)tick:(CADisplayLink *)l { 
    // 由外部函数驱动
    extern void ESPTick(void);
    ESPTick();
}
@end

static void *local_skel;

void ESPTick(void) {
    if (!gOverlay) return;
    // 菜单状态：valentinoState -> checks -> vis_enemy_enabled / vis_enemy_bbox
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSDictionary *st = [ud objectForKey:@"valentinoState"];
    NSDictionary *checks = [st isKindOfClass:[NSDictionary class]] ? st[@"checks"] : nil;
    static int decided = 0;
    if (!decided) {
        decided = 1;
        lg(@"state=%@ checks.count=%lu", st ? @"ok" : @"nil", (unsigned long)checks.count);
    }
    if (![checks isKindOfClass:[NSDictionary class]]) {
        gEnabled = 1;   // 菜单还没保存过状态时默认开启，先能看见框
    } else {
        id a = checks[@"vis_enemy_enabled"], b = checks[@"vis_enemy_bbox"];
        gEnabled = (a && [a boolValue] && b && [b boolValue]) ? 1 : 0;
    }
    if (!gEnabled) { ESPView *v = (ESPView *)gOverlay; if (v.rects.count) { v.rects = [NSMutableArray array]; [v setNeedsDisplay]; } return; }
    bind_once();
    if (!cSkeleton) cSkeleton = class_named("PlayerSkeleton");
    if (!cCamera) cCamera = class_named("Camera");
    if (!cObject) cObject = class_named("Object");
    static int once = 0;
    if (!once) { once = 1; lg(@"unity=%p skel=%p cam=%p obj=%p", gUnity, cSkeleton, cCamera, cObject); }
    if (!cSkeleton || !cCamera || !d_invoke) return;

    // Camera.main
    void *mMain = d_class_method(cCamera, "get_main", 0);
    void *exc = NULL;
    void *cam = mMain ? d_invoke(mMain, NULL, NULL, &exc) : NULL;
    if (!cam) return;
    void *w2s = d_class_method(cCamera, "WorldToScreenPoint", 1);
    if (!w2s) return;

    // FindObjectsOfType(PlayerSkeleton)
    void *mFind = d_class_method(cObject, "FindObjectsOfType", 1);
    if (!mFind || !d_class_type || !d_type_obj) return;
    void *t = d_type_obj(d_class_type(cSkeleton));
    if (!t) return;
    void *args[1] = { t };
    exc = NULL;
    void *arr = d_invoke(mFind, NULL, args, &exc);
    if (exc || !arr || !d_arr_len) return;
    int n = (int)d_arr_len(arr);
    if (n <= 0 || n > 64) return;
    void **el = (void **)((uint8_t *)arr + 0x20);

    CGFloat W = gOverlay.bounds.size.width, H = gOverlay.bounds.size.height;
    NSMutableArray *rects = [NSMutableArray array];
    for (int i = 0; i < n; i++) {
        void *sk = el[i]; if (!sk) continue;
        void *skCls = d_obj_class ? d_obj_class(sk) : cSkeleton;
        void *head = inst_field(sk, skCls, "_headBone");
        if (!head) head = inst_field(sk, skCls, "_body");
        void *headTr = head;
        float hp[3];
        if (!vec_of(headTr, hp)) continue;
        void *pel = inst_field(sk, skCls, "_pelvisBone");
        float pp[3];
        if (!vec_of(pel, pp)) { pp[0]=hp[0]; pp[1]=hp[1]-1.7f; pp[2]=hp[2]; }
        float hs[2], ps[2];
        if (!project(cam, w2s, hp, hs)) continue;
        if (!project(cam, w2s, pp, ps)) continue;
        if (hs[0] < -W || hs[0] > W*2 || hs[1] < -H || hs[1] > H*2) continue;
        CGFloat top = hs[1], bot = ps[1];
        if (bot <= top) continue;
        CGFloat hgt = bot - top;
        CGFloat wid = hgt * 0.52f;
        CGFloat x = hs[0] - wid * 0.5f;
        CGRect box = CGRectMake(x, top, wid, hgt);
        [rects addObject:[NSValue valueWithCGRect:box]];
    }
    ESPView *ov = (ESPView *)gOverlay;
    ov.rects = rects;
    [ov setNeedsDisplay];
}

void ESPBoxStart(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (gOverlay) return;
        UIWindow *w = nil;
        for (UIWindow *cw in UIApplication.sharedApplication.windows) { if (!cw.hidden) { w = cw; break; } }
        if (!w) w = UIApplication.sharedApplication.keyWindow;
        if (!w) { lg(@"无窗口"); return; }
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

void ESPBoxStop(void) { gEnabled = 0; }
void ESPBoxSetEnabled(int on) { gEnabled = on; lg(@"enabled=%d", on); }

__attribute__((constructor))
static void esp_ctor(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ ESPBoxStart(); });
}
