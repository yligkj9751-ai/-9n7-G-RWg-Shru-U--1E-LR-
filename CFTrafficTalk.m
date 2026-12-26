// CFTrafficTalk.m — CounterFlame Trashtalk dylib v4
// ============================================================
// 菜单：Neverlose 风格，屏幕正中大面板、可拖动、左侧导航 + 右侧内容
//   · TRASHTALK 分区：开关 / 配置列表 / 测试 / 重读 / 导入
//   · CLOUD     分区：填 GitHub 直链，拉取预览后一键启用
//   · VISUALS/MISC/SETTINGS：装饰性占位（灰态，点击显示空白占位页）
// 与 CounterFlameESP-ios-release.dylib 共存
//   · 不创建 UIWindow（子视图挂载，避免触发 ESP 的 window 通知）
//   · 全部 il2cpp 调用在主线程
//   · 符号只从 UnityFramework 镜像 dlsym
// ============================================================

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <stdint.h>
#import <stdarg.h>
#import <time.h>
#import <string.h>
#include <strings.h>
#import "valentino_glass.h"
#include "grenade_data.h"
#include <math.h>
#include <sys/mman.h>

// ============================================================
// 参数
// ============================================================
static const double kEngineWait      = 12.0;
static const double kUiRetryInterval = 2.0;
static const int    kUiRetryMax      = 30;
static const double kPollInterval    = 1.0;
static const double kKillDelay       = 0.6;
static const double kCooldown        = 1.0;   // 一秒一条
static const double kIdleSec         = 1.0;   // 一秒一条，不停
static const int    kMaxLineLen      = 110;

// ============================================================
// 全局
// ============================================================
static BOOL                       g_enabled   = NO;
static NSMutableArray<NSString*> *g_lines     = nil;
static NSMutableArray<NSString*> *g_cloudLines= nil;
static NSMutableArray<NSString*> *g_cfgNames  = nil;
static NSString                  *g_curCfg    = nil;
static int                        g_lineIndex = 0;
static int                        g_lastKills = -1;
static int                        g_lastRound = -1;
static int                        g_lastRows  = -1;
static double                     g_lastSent  = 0;
static pthread_mutex_t            g_mutex     = PTHREAD_MUTEX_INITIALIZER;

static void  tt_log(NSString *fmt, ...);
static void  load_config(NSString *name);
static NSArray<NSString*> *preset_names(void);
static NSString          *preset_body(NSString *name);

// ============================================================
// il2cpp 绑定
// ============================================================
typedef void       *(*f0)(void);
typedef void      **(*f_asm)(void *, size_t *);
typedef void       *(*f_img)(void *);
typedef const char *(*f_cstr)(void *);
typedef void       *(*f_cls_from_name)(void *, const char *, const char *);
typedef void       *(*f_meth_find)(void *, const char *, int);
typedef void       *(*f_invoke)(void *, void *, void **, void **);
typedef void       *(*f_str_new)(const char *);
typedef void       *(*f_cls_type)(void *);
typedef void       *(*f_type_obj)(void *);
typedef void       *(*f_obj_cls)(void *);
typedef void       *(*f_field_find)(void *, const char *);
typedef int         (*f_field_off)(void *);
typedef void        (*f_field_get)(void *, void *, void *);
typedef void        (*f_field_set)(void *, void *, void *);

static f0              p_domain_get;
static f_asm           p_domain_asm;
static f_img           p_asm_image;
static f_cstr          p_class_name;
static f_cls_from_name p_class_from_name;
static f_meth_find     p_method_find;
static f_invoke        p_invoke;
static f_str_new       p_string_new;
static f_cls_type      p_class_get_type;
static f_type_obj      p_type_get_object;
static f_obj_cls       p_object_get_class;
static f_field_find    p_field_find;
static f_field_off     p_field_offset;
static f_field_get     p_field_get;
static f_field_set     p_field_set;
typedef uint32_t (*f_arr_len)(void *);
typedef void *(*f_cls_methods)(void *, void **);
typedef const char *(*f_meth_name)(void *);
static f_arr_len       p_array_len;
typedef const char *(*f_str_chars)(void *);
static f_str_chars     p_str_chars;
static f_cls_methods   p_class_methods;
static f_meth_name     p_method_name;
typedef void *(*f_cls_parent)(void *);
static f_cls_parent    p_class_parent;

static int   g_rt_ready     = 0;
static void *g_unity_handle = NULL;

static void *cChatManager, *cPhotonNetwork, *cPlayer, *cUnityObject, *cKillFeedView, *cPlayerStatistic;
static void *cCamera, *cPlayerController, *cSkeleton, *cNetBody, *cFPBody, *cCamMove, *cFPSCamera, *cPlayerNetwork;
static void *g_chatInst = NULL;
static double g_chatInstAt = 0, g_lastFindAt = 0;
static void *g_feedInst = NULL, *g_rowsField = NULL;
static void *g_statInst = NULL, *g_killsField = NULL;

// ============================================================
// 日志
// ============================================================
static FILE *g_logf = NULL;
static pthread_mutex_t g_log_mutex = PTHREAD_MUTEX_INITIALIZER;

static void tt_log(NSString *fmt, ...)
{
    pthread_mutex_lock(&g_log_mutex);
    if (!g_logf) {
        NSString *doc = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
        NSString *p = [doc stringByAppendingPathComponent:@"cf_tt_log.txt"];
        g_logf = fopen([p fileSystemRepresentation], "a");
        if (!g_logf) g_logf = fopen("/tmp/cf_tt_log.txt", "a");
    }
    if (g_logf) {
        time_t t = time(NULL); struct tm tv; localtime_r(&t, &tv);
        fprintf(g_logf, "[%02d:%02d:%02d] ", tv.tm_hour, tv.tm_min, tv.tm_sec);
        va_list ap; va_start(ap, fmt);
        NSString *s = [[NSString alloc] initWithFormat:fmt arguments:ap];
        va_end(ap);
        fprintf(g_logf, "%s\n", [s UTF8String]);
        fflush(g_logf);
    }
    pthread_mutex_unlock(&g_log_mutex);
}

// ============================================================
// 配置
// ============================================================
static NSString *doc_dir(void)
{
    return [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
}
static NSString *cfg_dir(void)
{
    return [doc_dir() stringByAppendingPathComponent:@"tt_cfg"];
}
static void ensure_cfg_dir(void)
{
    [[NSFileManager defaultManager] createDirectoryAtPath:cfg_dir()
                              withIntermediateDirectories:YES attributes:nil error:NULL];
}
static NSArray<NSString*> *split_lines(NSString *s)
{
    NSMutableArray *a = [NSMutableArray array];
    if (!s.length) return a;
    for (NSString *raw in [s componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        NSString *t = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (t.length) [a addObject:t];
    }
    return a;
}
static void set_active_lines(NSArray<NSString*> *lines)
{
    pthread_mutex_lock(&g_mutex);
    g_lines = [lines mutableCopy];
    g_lineIndex = 0;
    pthread_mutex_unlock(&g_mutex);
}
static NSArray<NSString*> *preset_names(void)
{
    return @[@"默认嘲讽", @"挑衅加速", @"招人广告"];
}
static NSString *preset_body(NSString *name)
{
    if ([name isEqualToString:@"挑衅加速"])
        return @"？就这？\n经济局也送？\n下把你别站着\n菜就多练\n哥你手抖了？\n这一枪你打了三秒";
    if ([name isEqualToString:@"招人广告"])
        return @"添加QQ 2149207405免费变强";
    return @"1\ngg 打得漂亮\n菜就多练\n下手轻点哥\n？就这？\n下把你别站着\n经济局也送？";
}
static void refresh_cfg_names(void)
{
    ensure_cfg_dir();
    NSMutableArray *a = [NSMutableArray array];
    NSArray *files = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:cfg_dir() error:NULL];
    for (NSString *f in files) {
        if ([f.pathExtension.lowercaseString isEqualToString:@"txt"])
            [a addObject:[f stringByDeletingPathExtension]];
    }
    [a sortUsingSelector:@selector(compare:)];
    for (NSString *p in preset_names()) {
        if (![a containsObject:p]) [a addObject:p];
    }
    g_cfgNames = a;
}
static void load_config(NSString *name)
{
    if (!name.length) name = @"默认嘲讽";
    ensure_cfg_dir();
    NSString *path = [cfg_dir() stringByAppendingPathComponent:[name stringByAppendingString:@".txt"]];
    NSString *content = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL];
    if (!content.length) {
        NSString *body = preset_body(name);
        if (body.length) {
            [body writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
            content = body;
        }
    }
    if (!content.length) {
        NSString *legacy = [doc_dir() stringByAppendingPathComponent:@"taunts.txt"];
        content = [NSString stringWithContentsOfFile:legacy encoding:NSUTF8StringEncoding error:NULL];
    }
    NSArray *lines = split_lines(content);
    if (!lines.count) lines = split_lines(preset_body(@"默认嘲讽"));
    set_active_lines(lines);
    g_curCfg = name;
    [[NSUserDefaults standardUserDefaults] setObject:name forKey:@"tt_cur_cfg"];
    tt_log(@"config '%@' -> %lu lines", name, (unsigned long)lines.count);
}
static void boot_config(void)
{
    refresh_cfg_names();
    NSString *saved = [[NSUserDefaults standardUserDefaults] stringForKey:@"tt_cur_cfg"];
    if (saved.length && [g_cfgNames containsObject:saved]) load_config(saved);
    else if (g_cfgNames.count) load_config(g_cfgNames.firstObject);
}

// ============================================================
// 符号
// ============================================================
static void *unity_handle(void)
{
    if (g_unity_handle) return g_unity_handle;
    uint32_t n = _dyld_image_count();
    for (uint32_t i = 0; i < n; i++) {
        const char *nm = _dyld_get_image_name(i);
        if (!nm) continue;
        if (strstr(nm, "UnityFramework")) {
            void *h = dlopen(nm, RTLD_LAZY | RTLD_NOLOAD);
            if (h) { g_unity_handle = h; tt_log(@"unity: %s", nm); return h; }
        }
    }
    g_unity_handle = dlopen(NULL, RTLD_LAZY);
    return g_unity_handle;
}
static int rt_resolve(void)
{
    if (g_rt_ready) return 1;
    void *h = unity_handle();
    if (!h) return 0;
    struct { const char *n; void **p; int req; } T[] = {
        { "il2cpp_domain_get",                 (void**)&p_domain_get,      1 },
        { "il2cpp_domain_get_assemblies",      (void**)&p_domain_asm,      1 },
        { "il2cpp_assembly_get_image",         (void**)&p_asm_image,       1 },
        { "il2cpp_class_get_name",             (void**)&p_class_name,      1 },
        { "il2cpp_class_from_name",            (void**)&p_class_from_name, 0 },
        { "il2cpp_class_get_method_from_name", (void**)&p_method_find,     1 },
        { "il2cpp_runtime_invoke",             (void**)&p_invoke,          1 },
        { "il2cpp_string_new",                 (void**)&p_string_new,      1 },
        { "il2cpp_class_get_type",             (void**)&p_class_get_type,  0 },
        { "il2cpp_type_get_object",            (void**)&p_type_get_object, 0 },
        { "il2cpp_object_get_class",           (void**)&p_object_get_class,0 },
        { "il2cpp_class_get_field_from_name",  (void**)&p_field_find,      0 },
        { "il2cpp_field_get_offset",           (void**)&p_field_offset,    0 },
        { "il2cpp_field_get_value",            (void**)&p_field_get,       0 },
        { "il2cpp_field_set_value",            (void**)&p_field_set,       0 },
        { "il2cpp_array_length",               (void**)&p_array_len,       0 },
        { "il2cpp_string_chars",               (void**)&p_str_chars,       0 },
        { "il2cpp_class_get_methods",          (void**)&p_class_methods,   0 },
        { "il2cpp_method_get_name",            (void**)&p_method_name,     0 },
        { "il2cpp_class_get_parent",           (void**)&p_class_parent,    0 },
    };
    for (unsigned i = 0; i < sizeof(T)/sizeof(T[0]); i++) {
        *T[i].p = dlsym(h, T[i].n);
        if (!*T[i].p && T[i].req) { tt_log(@"missing %s", T[i].n); return 0; }
    }
    g_rt_ready = 1;
    tt_log(@"il2cpp ready");
    return 1;
}
static void *cls(NSString *ns, NSString *name)
{
    if (!g_rt_ready || !p_class_from_name) return NULL;
    void *dom = p_domain_get();
    if (!dom) return NULL;
    size_t c = 0;
    void **asms = p_domain_asm(dom, &c);
    if (!asms) return NULL;
    for (size_t i = 0; i < c; i++) {
        void *img = p_asm_image(asms[i]);
        if (!img) continue;
        void *k = p_class_from_name(img, [ns UTF8String], [name UTF8String]);
        if (k) return k;
    }
    return NULL;
}
static BOOL ensure_classes(void)
{
    if (!cChatManager)   cChatManager   = cls(@"ScarletWork.Game",   @"ChatManager");
    if (!cPhotonNetwork) cPhotonNetwork = cls(@"Photon.Pun",         @"PhotonNetwork");
    if (!cPlayer)        cPlayer        = cls(@"Photon.Realtime",    @"Player");
    if (!cUnityObject)   cUnityObject   = cls(@"UnityEngine",        @"Object");
    if (!cKillFeedView)  cKillFeedView  = cls(@"ScarletWork.Game.UI",@"KillFeedView");
    if (!cPlayerStatistic)cPlayerStatistic = cls(@"ScarletWork.Profile", @"PlayerStatistic");
    if (!cCamera)        cCamera        = cls(@"UnityEngine",         @"Camera");
    if (!cPlayerController)cPlayerController = cls(@"",              @"PlayerController");
    if (!cSkeleton)     cSkeleton     = cls(@"ScarletWork.Game",     @"PlayerSkeleton");
    if (!cNetBody)      cNetBody      = cls(@"ScarletWork.Game.Net", @"NetBody");
    if (!cFPBody)       cFPBody       = cls(@"ScarletWork.Game",     @"FirstPersonBody");
    if (!cCamMove)      cCamMove      = cls(@"ScarletWork.Game.Camera", @"CameraMovementController");
    if (!cFPSCamera)    cFPSCamera    = cls(@"ScarletWork.Game",     @"PlayerFPSCamera");
    if (!cPlayerNetwork) cPlayerNetwork = cls(@"",                  @"PlayerNetwork");
    return cChatManager && cPhotonNetwork && cPlayer && cUnityObject;
}
static BOOL class_is(void *obj, NSString *clsName)
{
    if (!obj || !p_object_get_class || !p_class_name) return NO;
    void *k = p_object_get_class(obj);
    const char *nm = k ? p_class_name(k) : NULL;
    return nm && strcmp(nm, [clsName UTF8String]) == 0;
}
static int invoke_int(void *method, void *inst, BOOL *ok)
{
    *ok = NO;
    if (!method) return -1;
    void *exc = NULL;
    void *ret = p_invoke(method, inst, NULL, &exc);
    if (exc || !ret) return -1;
    *ok = YES;
    return (int)(intptr_t)ret;
}
static void *find_object(void *c)
{
    if (!c) return NULL;
    if (!p_class_get_type || !p_type_get_object || !cUnityObject) return NULL;
    void *t = p_class_get_type(c);
    if (!t) return NULL;
    void *tobj = p_type_get_object(t);
    if (!tobj) return NULL;
    void *exc = NULL, *inst = NULL;
    void *f1 = p_method_find(cUnityObject, "FindObjectOfType", 1);
    if (f1) {
        void *a[1] = { tobj };
        inst = p_invoke(f1, NULL, a, &exc);
        if (exc) { inst = NULL; exc = NULL; }
    }
    if (!inst) {
        void *f2 = p_method_find(cUnityObject, "FindObjectOfType", 2);
        if (f2) {
            uint8_t inc = 1;
            void *a[2] = { tobj, &inc };
            inst = p_invoke(f2, NULL, a, &exc);
            if (exc) inst = NULL;
        }
    }
    return inst;
}

// ============================================================
// 发聊天
// ============================================================
static void *chat_instance(void)
{
    double now = [NSDate date].timeIntervalSince1970;
    if (g_chatInst && now - g_chatInstAt < 20) return g_chatInst;
    if (now - g_lastFindAt < 6) return g_chatInst;
    g_lastFindAt = now;
    void *inst = find_object(cChatManager);
    if (!inst) { tt_log(@"ChatManager 不在场景"); return NULL; }
    if (!class_is(inst, @"ChatManager")) { tt_log(@"实例类名不符"); return NULL; }
    g_chatInst = inst; g_chatInstAt = now;
    return inst;
}
static BOOL send_chat(NSString *msg)
{
    if (!g_rt_ready || !ensure_classes()) return NO;
    void *inst = chat_instance();
    if (!inst) return NO;
    NSString *text = msg;
    if ((int)text.length > kMaxLineLen) text = [text substringToIndex:kMaxLineLen];
    void *m = p_method_find(cChatManager, "Send", 2);
    if (!m) { tt_log(@"Send(string,bool) 缺失"); return NO; }
    void *arg = p_string_new([text UTF8String]);
    uint8_t team = 0;
    void *params[2] = { arg, &team };
    void *exc = NULL;
    void *ret = p_invoke(m, inst, params, &exc);
    if (exc) { tt_log(@"Send exc %p", exc); return NO; }
    int ok = (int)(intptr_t)ret;
    tt_log(@"Send=%d : %@", ok, text);
    return ok ? YES : NO;
}

// ============================================================
// 信号采集
// ============================================================
static int local_player(void **out)
{
    if (!cPhotonNetwork) return -1;
    void *lp = p_method_find(cPhotonNetwork, "get_LocalPlayer", 0);
    if (!lp) return -1;
    void *exc = NULL;
    void *pl = p_invoke(lp, NULL, NULL, &exc);
    if (exc || !pl) return -1;
    if (out) *out = pl;
    return 0;
}
static int object_count(void *listObj)
{
    if (!listObj || !p_object_get_class || !p_method_find) return -1;
    void *k = p_object_get_class(listObj);
    if (!k) return -1;
    void *gc = p_method_find(k, "get_Count", 0);
    if (!gc) return -1;
    BOOL ok = NO;
    int n = invoke_int(gc, listObj, &ok);
    return ok ? n : -1;
}
static int rows_count(void)
{
    if (!cKillFeedView || !p_field_find || !p_field_get) return -1;
    if (!g_feedInst) g_feedInst = find_object(cKillFeedView);
    if (!g_feedInst) return -1;
    if (!g_rowsField) g_rowsField = p_field_find(cKillFeedView, "_rows");
    if (!g_rowsField) return -1;
    void *list = NULL;
    p_field_get(g_feedInst, g_rowsField, &list);
    return object_count(list);
}
static int stat_kills(void)
{
    if (!cPlayerStatistic || !p_field_find || !p_field_get) return -1;
    if (!g_statInst) g_statInst = find_object(cPlayerStatistic);
    if (!g_statInst) return -1;
    if (!g_killsField) g_killsField = p_field_find(cPlayerStatistic, "Kills");
    if (!g_killsField) return -1;
    int v = -1;
    p_field_get(g_statInst, g_killsField, &v);
    return v;
}

typedef struct { int kills, round, rows, career; } cf_sig_t;

static cf_sig_t read_signals(void)
{
    cf_sig_t s = { -1, -1, -1, -1 };
    void *pl = NULL;
    if (local_player(&pl) == 0 && pl) {
        void *pc = p_object_get_class ? p_object_get_class(pl) : cPlayer;
        if (pc) {
            void *mK = p_method_find(pc, "get_Kills", 0);
            if (mK) { BOOL ok = NO; int v = invoke_int(mK, pl, &ok); if (ok) s.kills = v; }
            void *mR = p_method_find(pc, "get_KillsOnRound", 0);
            if (mR) { BOOL ok = NO; int v = invoke_int(mR, pl, &ok); if (ok) s.round = v; }
        }
    }
    s.rows = rows_count();
    s.career = stat_kills();
    return s;
}


// ============================================================
// ESP 模块（读坐标 + 屏幕投影，不依赖 hook）
// ============================================================
#define ESP_MAX 48
typedef struct { float x, y, w, h; int hp; int dead; } esp_box_t;
static esp_box_t g_boxes[ESP_MAX];
static float     g_esp_scale = 3.0f;   // 屏幕缩放（WorldToScreenPoint 返回像素，视图用的是点）
static int       g_box_n = 0;
static int       g_esp_on = 0;

static void *method_inherited(void *k, const char *name, int argc)
{
    for (int d = 0; d < 12 && k; d++) {
        void *m = p_method_find(k, name, argc);
        if (m) return m;
        k = p_class_parent ? p_class_parent(k) : NULL;
    }
    return NULL;
}

static void *find_objects_of_type(void *c)
{
    if (!c || !cUnityObject) return NULL;
    void *t = p_class_get_type(c);
    if (!t) return NULL;
    void *tobj = p_type_get_object(t);
    if (!tobj) return NULL;
    void *m1 = p_method_find(cUnityObject, "FindObjectsOfType", 1);
    if (!m1) return NULL;
    void *exc = NULL, *a[1] = { tobj };
    void *arr = p_invoke(m1, NULL, a, &exc);
    if (exc) return NULL;
    return arr;
}

static void *camera_main(void)
{
    if (!cCamera) return NULL;
    void *m = p_method_find(cCamera, "get_main", 0);
    if (!m) return NULL;
    void *exc = NULL;
    return p_invoke(m, NULL, NULL, &exc);
}

// Vector3 返回值统一按 float* 读（il2cpp 对值类型返回指向结构体的指针）
static int vec_ok(const float v[3])
{
    for (int i = 0; i < 3; i++) {
        if (v[i] != v[i]) return 0;
        if (v[i] > 1e6f || v[i] < -1e6f) return 0;
    }
    return 1;
}

static int read_vec3(void *ret, float out[3])
{
    if (!ret) return 0;
    float *f = (float *)ret;
    out[0] = f[0]; out[1] = f[1]; out[2] = f[2];
    if (out[0] != out[0] || out[1] != out[1] || out[2] != out[2]) return 0;   // NaN
    if (out[0] > 1e6f || out[0] < -1e6f) return 0;
    if (out[1] > 1e6f || out[1] < -1e6f) return 0;
    if (out[2] > 1e6f || out[2] < -1e6f) return 0;
    return 1;
}

static int esp_compute(float screenW, float screenH)
{
    g_box_n = 0;
    if (!g_rt_ready || !cPlayerController || !cCamera) return 0;

    void *cam = camera_main();
    if (!cam) { return 0; }
    void *camCls = p_object_get_class ? p_object_get_class(cam) : cCamera;
    void *w2s = p_method_find(camCls, "WorldToScreenPoint", 1);
    if (!w2s) return 0;

    void *arr = find_objects_of_type(cPlayerController);
    if (!arr || !p_array_len) return 0;
    int n = (int)p_array_len(arr);
    if (n <= 0) return 0;
    if (n > 64) n = 64;
    void **elems = (void **)((uint8_t *)arr + 0x20);

    int made = 0;
    for (int i = 0; i < n && made < ESP_MAX; i++) {
        void *pc = elems[i];
        if (!pc) continue;
        void *pcCls = p_object_get_class ? p_object_get_class(pc) : cPlayerController;
        if (!pcCls) continue;

        int dead = 0;
        void *dM = p_method_find(pcCls, "get_IsDeath", 0);
        if (dM) { BOOL ok = NO; int v = invoke_int(dM, pc, &ok); if (ok) dead = v; }
        if (dead) continue;

        void *tM = method_inherited(pcCls, "get_transform", 0);
        if (!tM) continue;
        void *exc = NULL;
        void *tr = p_invoke(tM, pc, NULL, &exc);
        if (exc || !tr) continue;
        void *trCls = p_object_get_class ? p_object_get_class(tr) : NULL;
        if (!trCls) continue;
        float w[3] = {0, 0, 0};
        void *pInj = method_inherited(trCls, "get_position_Injected", 1);
        if (pInj) {
            void *pa[1] = { w };
            exc = NULL;
            p_invoke(pInj, tr, pa, &exc);
            if (exc) continue;
            if (!vec_ok(w)) continue;
            if (w[0] == 0 && w[1] == 0 && w[2] == 0) continue;
        } else {
            void *pM = method_inherited(trCls, "get_position", 0);
            if (!pM) continue;
            exc = NULL;
            void *pRet = p_invoke(pM, tr, NULL, &exc);
            if (exc || !read_vec3(pRet, w)) continue;
        }

        // 头 + 偏移（Unity 单位）
        float feet[3] = { w[0], w[1] + 0.02f, w[2] };
        float head[3] = { w[0], w[1] + 1.72f, w[2] };

        float sFeet[3], sHead[3];
        void *a1[1] = { feet };
        exc = NULL; void *r1 = p_invoke(w2s, cam, a1, &exc);
        if (exc || !read_vec3(r1, sFeet)) continue;
        void *a2[1] = { head };
        exc = NULL; void *r2 = p_invoke(w2s, cam, a2, &exc);
        if (exc || !read_vec3(r2, sHead)) continue;

        if (sFeet[2] < 0.1f || sHead[2] < 0.1f) continue;   // 在相机后面
        if (sFeet[0] < -200 || sFeet[0] > screenW + 200) continue;
        if (sFeet[1] < -400 || sFeet[1] > screenH + 400) continue;

        float sc = (g_esp_scale > 0.5f) ? g_esp_scale : 1.0f;
        float fx = sFeet[0] / sc;
        float fy = (screenH - sFeet[1]) / sc;
        float hy = (screenH - sHead[1]) / sc;
        float boxH = fy - hy;
        if (boxH < 6 || boxH > (screenH / sc)) continue;
        float boxW = boxH * 0.55f;

        int hp = -1;
        void *hM = p_method_find(pcCls, "get_Health", 0);
        if (hM) { BOOL ok = NO; int v = invoke_int(hM, pc, &ok); if (ok) hp = v; }

        esp_box_t *b = &g_boxes[made];
        b->x = fx - boxW * 0.5f;
        b->y = hy;
        b->w = boxW;
        b->h = boxH;
        b->hp = hp;
        b->dead = 0;
        made++;
    }
    g_box_n = made;
    return made;
}



// ============================================================
// 第三人称 / Anti-Aim（pitch + yaw 解耦，XYZW 欧拉 YXZ）
// ============================================================
static int   g_tp_on  = 0;
static float g_tp_dist = 3.0f;
static void tp_apply(void);
static void *cArmsCtl = NULL;
static void *cNetArms = NULL;
static void *cLife = NULL;
static void *g_armsInst = NULL;
static int   g_ns_on = 0, g_dt_on = 0, g_rf_on = 0;
static int   g_ns_count = 0;
static double g_dt_last = 0;
static double g_dt_readyAt = 0;
static void *g_dtTramp = NULL;
static int   g_dtHookOk = 0, g_dtTried = 0;

static int   in_unity_text(void *p);
static int   install_b_hook(void *target, void *repl);
static int   g_dryRun = 1;
static int   install_ptr_hook(void *mi, void *wrapper, void **orig);
static int   install_trampoline(void *target, void *wrapper, void **outTramp);
static void *ensure_cam_move(void);
static void *g_unityHdr = NULL;
static intptr_t g_unitySlide = 0;
static void *obj_field(void *inst, void *cls, NSString *name);
static void *transform_of(void *go);
static void *local_controller(void);
static void  aa_apply(void);
static void  tp_apply(void);
static void *cls(NSString *ns, NSString *name);

static void *cls_any(NSString *name)
{
    void *k = cls(@"", name);
    if (!k) k = cls(@"ScarletWork.Game", name);
    if (!k) k = cls(@"ScarletWork.Game.Net", name);
    return k;
}

static void *method_native(void *mi)
{
    if (!mi) return NULL;
    void *p0 = *(void **)mi;
    void *p1 = *(void **)((uint8_t *)mi + 8);
    if (p0 && in_unity_text(p0)) return p0;
    if (p1 && in_unity_text(p1)) return p1;
    return NULL;
}

static void *ensure_arms(void)
{
    if (g_armsInst) return g_armsInst;
    if (!cArmsCtl) cArmsCtl = cls_any(@"ArmsController");
    if (!cArmsCtl) return NULL;
    void *arr = find_objects_of_type(cArmsCtl);
    if (arr && p_array_len && p_array_len(arr) > 0)
        g_armsInst = ((void **)((uint8_t *)arr + 0x20))[0];
    if (g_armsInst && !class_is(g_armsInst, @"ArmsController")) g_armsInst = NULL;
    if (g_armsInst) tt_log(@"arms=%p", g_armsInst);
    else tt_log(@"arms: 实例未找到/类名不符");
    return g_armsInst;
}

static int  g_nsHookOk = 0;
static int  g_nsTried = 0;

// 被 hook 的 get_NextShotSpread 替身：永远返回 0（无扩散）
static float ns_zero(void *self) { (void)self; return 0.0f; }

static void try_ns_hook(void)
{
    if (!g_ns_on || g_nsHookOk || g_nsTried >= 60) return;
    g_nsTried++;
    void *a = ensure_arms();
    if (!a) return;
    void *k = p_object_get_class ? p_object_get_class(a) : cArmsCtl;
    if (!k) return;
    void *mi = p_method_find(k, "get_NextShotSpread", 0);
    if (!mi) mi = p_method_find(k, "get_ScopeInaccuracy", 0);
    if (!mi) { if (g_nsTried == 1) tt_log(@"ns: 无 spread getter"); return; }
    // 调用一次强制 IL2CPP 编译出本地代码
    BOOL ok = NO;
    invoke_int(mi, a, &ok);
    void *fp = method_native(mi);
    if (!fp) { if (g_nsTried == 10) tt_log(@"ns: native 仍为 0"); return; }
    int rc = install_b_hook(fp, (void *)ns_zero);
    tt_log(@"ns: hook target=%p rc=%d", fp, rc);
    if (rc == 0) g_nsHookOk = 1;
}

static void dt_second_shot(void *self, void *a1, void *a2, void *a3)
{
    if (g_dtTramp) ((void (*)(void *, void *, void *, void *))g_dtTramp)(self, a1, a2, a3);
}

static void dt_shoot_probe(void *self, void *a1, void *a2, void *a3)
{
    if (g_dtTramp) ((void (*)(void *, void *, void *, void *))g_dtTramp)(self, a1, a2, a3);

    if (g_ns_on) g_ns_count++;

    if (g_rf_on) {
        for (int i = 1; i <= 9; i++) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * i * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                if (g_rf_on) dt_second_shot(self, a1, a2, a3);
            });
        }
    }

    if (g_dt_on) {
        double now = [NSDate date].timeIntervalSince1970;
        if (now >= g_dt_readyAt && (now - g_dt_last) > 0.30) {
            g_dt_last = now;
            g_dt_readyAt = now + 2.0;      // 两秒充能
            if (g_dtTramp) {
                double d = now;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.06 * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{
                    if (g_dt_on) dt_second_shot(self, a1, a2, a3);
                    g_dt_last = d;
                });
            }
        }
    }
}

static void try_dt_hook(void)
{
    if (g_dtHookOk || g_dtTried >= 30) return;
    g_dtTried++;
    if (!cNetArms) cNetArms = cls(@"ScarletWork.Game.Net", @"NetArms");
    if (!cNetArms) return;
    void *mi = p_method_find(cNetArms, "Shoot", 3);
    if (!mi) mi = p_method_find(cNetArms, "Shot", 1);
    if (!mi) {
        if (!cLife) cLife = cls(@"ScarletWork.Game.Life", @"PlayerLife");
        if (cLife) mi = p_method_find(cLife, "Fire", 2);
    }
    if (!mi) { if (g_dtTried == 1) tt_log(@"dt: 无可用开火方法"); return; }
    void *fp = method_native(mi);
    if (!fp) { if (g_dtTried == 5) tt_log(@"dt: native=0"); return; }
    int rc = install_trampoline(fp, (void *)dt_shoot_probe, &g_dtTramp);
    tt_log(@"dt: Shoot target=%p rc=%d", fp, rc);
    if (rc == 0) g_dtHookOk = 1;
}



static void *g_netBody = NULL;
static int   g_tpSaved = 0;
static void *g_tpNodes[3] = { NULL, NULL, NULL };
static float g_tpOrig[3][3] = { {0,0,0}, {0,0,0}, {0,0,0} };
static void *g_fpBody = NULL;
static void *g_camMove = NULL;
static float g_netYawOrig = 0, g_netPitchOrig = 0;
static int   g_netOrigValid = 0;
static void *g_skelInst = NULL;
static double g_skelAt = 0;
static void *g_skelTr   = NULL;
static void *g_headTr   = NULL;
static int   g_origValid = 0;
static int   g_headOrigValid2 = 0;
static float g_netHeadOrig[4] = { 0, 0, 0, 1 };
static void *g_netHeadTr = NULL;
static void *g_chestTr = NULL;
static float g_chestOrig[4] = { 0, 0, 0, 1 };
static int   g_chestOrigValid = 0;
static float g_bodyOrig[4] = { 0, 0, 0, 1 };
static float g_headOrig[4] = { 0, 0, 0, 1 };

// ============================================================
// Ragebot：选靶（屏幕最近）+ 视角转向（Aimbot）
// ============================================================
static int    g_aim_on = 0;
static void  *g_target = NULL;
static float  g_targetDist = 0;

static float v3len(const float v[3]){ return sqrtf(v[0]*v[0]+v[1]*v[1]+v[2]*v[2]); }

static int pos_of(void *tr, float out[3])
{
    if (!tr) return 0;
    void *k = p_object_get_class ? p_object_get_class(tr) : NULL;
    void *m = method_inherited(k, "get_position_Injected", 1);
    if (!m) return 0;
    out[0]=0; out[1]=0; out[2]=0;
    void *a[1] = { out };
    void *exc = NULL;
    p_invoke(m, tr, a, &exc);
    return exc ? 0 : vec_ok(out);
}

static void aim_scan(void)
{
    if (!g_aim_on || !g_skelInst || !cSkeleton) return;
    void *cam = camera_main();
    if (!cam) return;
    void *camCls = p_object_get_class ? p_object_get_class(cam) : cCamera;
    void *w2s = p_method_find(camCls, "WorldToScreenPoint", 1);
    if (!w2s) return;

    CGFloat W = [UIScreen mainScreen].bounds.size.width;
    CGFloat H = [UIScreen mainScreen].bounds.size.height;
    CGFloat cx = W * 0.5, cy = H * 0.5;

    void *best = NULL; float bestD = 1e9f; float bestDist = 0;
    void *arr = find_objects_of_type(cSkeleton);
    if (!arr || !p_array_len) return;
    int n = (int)p_array_len(arr);
    if (n <= 0 || n > 64) return;
    void **el = (void **)((uint8_t *)arr + 0x20);

    for (int i = 0; i < n; i++) {
        void *cand = el[i];
        if (!cand || cand == g_skelInst) continue;
        void *ck = p_object_get_class ? p_object_get_class(cand) : cSkeleton;
        void *headObj = obj_field(cand, ck, @"_headBone");
        void *headTr = transform_of(headObj);
        float head[3];
        if (!pos_of(headTr, head)) continue;

        void *a1[1] = { head };
        void *exc = NULL;
        void *sp = p_invoke(w2s, cam, a1, &exc);
        if (exc || !sp) continue;
        float *s3 = (float *)sp;
        if (!vec_ok(s3) || s3[2] < 0.1f) continue;
        CGFloat sx = s3[0] / [UIScreen mainScreen].scale;
        CGFloat sy = H - s3[1] / [UIScreen mainScreen].scale;
        if (sx < 0 || sx > W || sy < 0 || sy > H) continue;

        float d = sqrtf((sx-cx)*(sx-cx) + (sy-cy)*(sy-cy));
        if (d < bestD) {
            bestD = d; best = cand;
            float camPos[3];
            void *camTr = transform_of(cam);
            if (pos_of(camTr, camPos)) bestDist = v3len((float[3]){head[0]-camPos[0], head[1]-camPos[1], head[2]-camPos[2]});
        }
    }
    g_target = best; g_targetDist = bestDist;
    static int lg = 0;
    if (!lg && best) { lg = 1; tt_log(@"aim: lock dist=%.1f", g_targetDist); }
}

static void aim_apply(void)
{
    if (!g_aim_on || !g_target) return;
    ensure_cam_move();
    if (!g_camMove) return;
    void *ck = p_object_get_class ? p_object_get_class(g_target) : cSkeleton;
    (void)ck;
    // 目标头骨世界坐标
    void *skCls = p_object_get_class ? p_object_get_class(g_target) : cSkeleton;
    void *headObj = obj_field(g_target, skCls, @"_headBone");
    void *headTr = transform_of(headObj);
    float head[3];
    if (!pos_of(headTr, head)) return;
    // 相机世界坐标
    void *cam = camera_main();
    if (!cam) return;
    float camPos[3];
    void *camTr = transform_of(cam);
    if (!pos_of(camTr, camPos)) return;

    float dx = head[0]-camPos[0], dy = head[1]-camPos[1], dz = head[2]-camPos[2];
    float yaw = atan2f(dx, dz) * 180.0f / (float)M_PI;
    float pitch = -atan2f(dy, sqrtf(dx*dx+dz*dz)) * 180.0f / (float)M_PI;
    if (yaw > 180) yaw -= 360; if (yaw < -180) yaw += 360;

    void *fy = p_field_find(cCamMove, "yaw");
    void *fp = p_field_find(cCamMove, "pitch");
    if (fy) p_field_set(g_camMove, fy, &yaw);
    if (fp) p_field_set(g_camMove, fp, &pitch);
}


// ============================================================
// 诊断：打印 MethodInfo 前 96 字节，标出哪些槽位落在 __TEXT
// 只需要一次，用来确定 methodPointer 的真实偏移
// ============================================================
static void dump_mi(const char *label, void *mi)
{
    if (!mi) { tt_log(@"MI %s = NULL", label); return; }
    tt_log(@"MI %s @ %p", label, mi);
    int codeSlots = 0;
    for (int off = 0; off <= 88; off += 8) {
        void *v = *(void **)((uint8_t *)mi + off);
        int inText = (v && in_unity_text(v)) ? 1 : 0;
        if (inText) codeSlots++;
        tt_log(@"  +%02d = %p%s", off, v, inText ? "  <TEXT>" : "");
    }
    tt_log(@"  => %s codeSlots=%d", label, codeSlots);
}

static void dump_methods(void)
{
    static int done = 0;
    if (done) return;
    done = 1;
    tt_log(@"===== MethodInfo 布局诊断 begin =====");
    tt_log(@"unity hdr=%p slide=%#lx textRange=[%#lx,%#lx]" ,
           g_unityHdr, (long)g_unitySlide, 0UL, 0UL);

    if (!cNetArms) cNetArms = cls(@"ScarletWork.Game.Net", @"NetArms");
    if (cNetArms) {
        dump_mi("NetArms.Shoot(3)", p_method_find(cNetArms, "Shoot", 3));
        dump_mi("NetArms.Shot(1)", p_method_find(cNetArms, "Shot", 1));
    }
    if (!cPlayerNetwork) cPlayerNetwork = cls_any(@"PlayerNetwork");
    if (cPlayerNetwork) dump_mi("PlayerNetwork.Write(1)", p_method_find(cPlayerNetwork, "Write", 1));

    void *a = ensure_arms();
    if (a) {
        void *k = p_object_get_class(a);
        dump_mi("ArmsController.get_NextShotSpread(0)", p_method_find(k, "get_NextShotSpread", 0));
        dump_mi("ArmsController.get_ScopeInaccuracy(0)", p_method_find(k, "get_ScopeInaccuracy", 0));
    }
    if (!cFPSCamera) cFPSCamera = cls_any(@"PlayerFPSCamera");
    if (cFPSCamera) dump_mi("PlayerFPSCamera.LateUpdate(0)", p_method_find(cFPSCamera, "LateUpdate", 0));

    tt_log(@"===== MethodInfo 布局诊断 end =====");
}


// ============================================================
// 开火钩子（NetArms::Shoot(3)）—— 现在 methodPointer 已确定在 +0
// ============================================================
static void *g_shootTramp = NULL;
static int   g_shootOk = 0, g_shootTried = 0, g_shootLogged = 0;

static void shoot_probe(void *self, void *a1, void *a2, void *a3)
{
    if (!g_shootLogged) {
        g_shootLogged = 1;
        tt_log(@"shoot: self=%p a1=%p a2=%p a3=%p", self, a1, a2, a3);
    }
    if (g_shootTramp) ((void (*)(void *, void *, void *, void *))g_shootTramp)(self, a1, a2, a3);
    if (g_ns_on) g_ns_count++;
}

static void try_shoot_hook(void)
{
    if (g_shootTried >= 1) return;      // 只探一次，不补丁、不崩
    g_shootTried++;
    if (!cNetArms) cNetArms = cls(@"ScarletWork.Game.Net", @"NetArms");
    if (!cNetArms) { tt_log(@"shoot: 无 NetArms 类"); return; }
    void *mi = p_method_find(cNetArms, "Shoot", 3);
    if (!mi) { tt_log(@"shoot: 无 Shoot(3)"); return; }
    void *fp = method_native(mi);
    tt_log(@"shoot: probe mi=%p native=%p", mi, fp);
    if (!fp) return;
    // 只读前 4 条指令，判断能不能安全打补丁
    uint32_t *w = (uint32_t *)fp;
    tt_log(@"shoot: ins %08x %08x %08x %08x", w[0], w[1], w[2], w[3]);
    int pcrel = 0;
    for (int i = 0; i < 4; i++) {
        uint32_t t = w[i];
        if ((t & 0x7C000000u) == 0x14000000u) pcrel = 1;
        if ((t & 0x7C000000u) == 0x94000000u) pcrel = 1;
        if ((t & 0x1F000000u) == 0x10000000u) pcrel = 1;
        if ((t & 0x3B000000u) == 0x18000000u) pcrel = 1;
    }
    tt_log(@"shoot: pcrel=%d（0 表示可以安全 trampoline）", pcrel);
}


static void *cGrenadeCtl = NULL;
static void *g_fireTramp = NULL;
static int   g_fireOk = 0, g_fireTried = 0;
static int   g_gh_releaseFrames = 0;
static int   g_gh_autoThrow = 0;

// 当前房间名（如 de_mirage / mirage）→ 只取地图部分

typedef struct {
    char  map[32];
    char  name[72];
    char  move[20];
    char  weapon[20];
    float x, y, z, pitch, yaw;
} gh_line_t;

static gh_line_t g_gh[400];
static int   g_gh_n = 0;
static int   g_gh_on = 0;
static int   g_gh_auto = 0;
static char  g_gh_map[32] = {0};
static char  g_gh_text[320] = {0};
static float g_gh_dist = 0;

static void gh_parse(void)
{
    if (g_gh_n) return;
    for (int i = 0; i < kGrenadeLineCount && g_gh_n < 400; i++) {
        const char *l = kGrenadeLines[i];
        if (!l || !*l) continue;
        if (strncmp(l, "map,", 4) == 0) continue;
        char buf[512];
        strncpy(buf, l, sizeof(buf) - 1); buf[sizeof(buf) - 1] = 0;
        char *f[10] = {0};
        int n = 0; char *p = buf;
        while (n < 10) { f[n++] = p; char *c = strchr(p, ','); if (!c) break; *c = 0; p = c + 1; }
        if (n < 9) continue;
        gh_line_t *g = &g_gh[g_gh_n];
        snprintf(g->map, sizeof(g->map), "%s", f[0]);
        snprintf(g->name, sizeof(g->name), "%s", f[1]);
        snprintf(g->move, sizeof(g->move), "%s", f[2]);
        snprintf(g->weapon, sizeof(g->weapon), "%s", f[4] ? f[4] : "");
        g->x = (float)atof(f[5]); g->y = (float)atof(f[6]); g->z = (float)atof(f[7]);
        g->pitch = (float)atof(f[8]); g->yaw = (float)atof(f[9]);
        g_gh_n++;
    }
    tt_log(@"grenade: %d points loaded", g_gh_n);
}

static void gh_get_map(char out[32])
{
    out[0] = 0;
    if (!cPhotonNetwork || !p_method_find) return;
    void *mRoom = p_method_find(cPhotonNetwork, "get_CurrentRoom", 0);
    if (!mRoom) return;
    void *exc = NULL;
    void *room = p_invoke(mRoom, NULL, NULL, &exc);
    if (exc || !room) return;
    void *rk = p_object_get_class ? p_object_get_class(room) : NULL;
    if (!rk) return;
    void *mName = p_method_find(rk, "get_Name", 0);
    if (!mName) return;
    exc = NULL;
    void *str = p_invoke(mName, room, NULL, &exc);
    if (exc || !str || !p_str_chars) return;
    const char *c = p_str_chars(str);
    if (!c) return;
    // 取 "de_xxx" / "xxx" 里的地图名
    const char *q = strstr(c, "de_");
    if (!q) q = strstr(c, "cs_");
    if (!q) q = c;
    int i = 0;
    while (q[i] && i < 31) { char ch = q[i]; out[i] = (ch >= 'A' && ch <= 'Z') ? ch + 32 : ch; i++; }
    out[i] = 0;
    // 去掉可能的后缀（_v1 等）
    char *u = strrchr(out, '_');
    if (u && u != out + 2) { /* 保留 de_xxx 本体 */ }
}
static const char *gh_weapon_kind(void)
{
    static const char *kinds[] = { "smoke", "molotov", "flash", "hegrenade", "grenade" };
    static int logged = 0;
    void *pc = local_controller();
    if (!pc) return NULL;
    void *k = p_object_get_class ? p_object_get_class(pc) : cPlayerController;
    if (!k) return NULL;
    void *arms = obj_field(pc, k, @"_armsController");
    if (!arms) { if (!logged) { logged = 1; tt_log(@"gh: 无 _armsController"); } return NULL; }
    void *ak = p_object_get_class ? p_object_get_class(arms) : NULL;
    if (!ak) return NULL;
    void *mw = method_inherited(ak, "get_MainWeapon", 0);
    if (!mw) { if (!logged) { logged = 1; tt_log(@"gh: 无 get_MainWeapon"); } return NULL; }
    void *exc = NULL;
    void *w = p_invoke(mw, arms, NULL, &exc);
    if (exc || !w) return NULL;
    void *wk = p_object_get_class ? p_object_get_class(w) : NULL;
    const char *cn = (wk && p_class_name) ? p_class_name(wk) : NULL;
    if (!logged) { logged = 1; tt_log(@"gh: weapon class=%s", cn ? cn : "?"); }
    if (!cn) return NULL;
    for (int i = 0; i < 5; i++) {
        if (strcasestr(cn, kinds[i])) return kinds[i];
    }
    return NULL;
}

static void gh_update(void)
{
    if (!g_gh_on) return;
    gh_parse();
    if (g_gh_n == 0) return;

    void *pc = local_controller();
    if (!pc) return;
    void *tr = transform_of(pc);
    float pos[3];
    if (!pos_of(tr, pos)) return;

    if (!g_gh_map[0]) gh_get_map(g_gh_map);

    // 坐标标定：CSV 是 Source 单位，Unity 是米，先找出缩放系数
    static float s_scale = 0.0f;
    if (s_scale <= 0.0f) {
        static const float cand[] = { 0.01f, 0.02f, 0.0254f, 0.05f, 0.1f };
        float bestS = 0, bestD = 1e9f;
        for (int ci = 0; ci < 5; ci++) {
            float sc = cand[ci], md = 1e9f;
            for (int i = 0; i < g_gh_n; i++) {
                gh_line_t *g = &g_gh[i];
                if (g_gh_map[0] && !strstr(g->map, g_gh_map)) continue;
                float dx = g->x * sc - pos[0], dy = g->y * sc - pos[1], dz = g->z * sc - pos[2];
                float d = sqrtf(dx*dx + dy*dy + dz*dz);
                if (d < md) md = d;
            }
            if (md < bestD) { bestD = md; bestS = sc; }
        }
        s_scale = bestS > 0 ? bestS : 0.0254f;
        tt_log(@"gh: 标定 scale=%.4f minDist=%.2f pos=(%.2f,%.2f,%.2f) map=%s",
               s_scale, bestD, pos[0], pos[1], pos[2], g_gh_map[0] ? g_gh_map : "?");
    }

    const char *kind = gh_weapon_kind();

    // 先按 地图+投掷物 过滤；若一个都没有，逐级放宽
    float best = 1e9f; gh_line_t *hit = NULL;
    for (int pass = 0; pass < 3 && !hit; pass++) {
        for (int i = 0; i < g_gh_n; i++) {
            gh_line_t *g = &g_gh[i];
            if (pass < 2 && g_gh_map[0] && !strstr(g->map, g_gh_map)) continue;
            if (pass == 0 && kind && strcasestr(g->weapon, kind) == NULL) continue;
            float dx = g->x * s_scale - pos[0];
            float dy = g->y * s_scale - pos[1];
            float dz = g->z * s_scale - pos[2];
            float d = sqrtf(dx*dx + dy*dy + dz*dz);
            if (d < best) { best = d; hit = g; }
        }
        if (!hit) tt_log(@"gh: pass%d 无匹配（kind=%s map=%s）", pass, kind ? kind : "-", g_gh_map[0] ? g_gh_map : "-");
    }
    g_gh_dist = best;
    static double lastThrow = 0;
    double nowt = [NSDate date].timeIntervalSince1970;
    if (hit && best < 0.6f && g_gh_autoThrow && g_fireOk && (nowt - lastThrow) > 1.5) {
        lastThrow = nowt;
        g_gh_releaseFrames = 12;                    // 松手 ~0.2s，让游戏完成投掷
        tt_log(@"autothrow: 触发 %s dist=%.2f", hit->name, best);
    }
    if (g_gh_releaseFrames > 0) g_gh_releaseFrames--;
    if (hit && best < 1.0f && g_gh_auto) {          // 站到点位：自动把视角对准该点位
        ensure_cam_move();
        if (g_camMove) {
            float y = hit->yaw, pi = hit->pitch;
            void *fy = p_field_find(cCamMove, "yaw");
            void *fp = p_field_find(cCamMove, "pitch");
            if (fy) p_field_set(g_camMove, fy, &y);
            if (fp) p_field_set(g_camMove, fp, &pi);
        }
    }
    if (!hit || best > 6.0f) { snprintf(g_gh_text, sizeof(g_gh_text), "%s · 附近无点位", g_gh_map[0] ? g_gh_map : "?"); return; }
    snprintf(g_gh_text, sizeof(g_gh_text),
             "%s  |  偏差 %.1f  |  目标 %.1f°/%.1f°  |  %s %s%s",
             hit->name, best, hit->pitch, hit->yaw, hit->weapon,
             (hit->move[0] && strcmp(hit->move, "left") != 0) ? hit->move : "",
             best < 1.0f ? "  ★就位" : "");
}





// ============================================================
// 自动投掷：钩 GrenadeController::IsFirePressed，到点强制返回“已松手”
// ============================================================

static int fire_pressed_probe(void *self, void *m)
{
    int r = 0;
    if (g_fireTramp) r = ((int (*)(void *, void *))g_fireTramp)(self, m);
    if (g_gh_releaseFrames > 0) return 0;      // 强制“已松手” → 游戏执行投掷
    return r;
}

static void try_fire_hook(void)
{
    if (g_fireOk || g_fireTried >= 6) return;
    g_fireTried++;
    if (!cGrenadeCtl) cGrenadeCtl = cls(@"ScarletWork.Game.Grenades", @"GrenadeController");
    if (!cGrenadeCtl) { tt_log(@"firehook: 无 GrenadeController"); return; }
    void *mi = p_method_find(cGrenadeCtl, "IsFirePressed", 0);
    if (!mi) { tt_log(@"firehook: 无 IsFirePressed"); return; }
    int rc = install_ptr_hook(mi, (void *)fire_pressed_probe, &g_fireTramp);
    tt_log(@"firehook: mi=%p rc=%d", mi, rc);
    if (rc == 0) g_fireOk = 1;
}



// MethodInfo 指针替换钩子（不碰 __TEXT，避免 mprotect 代码页被杀）
static int install_ptr_hook(void *mi, void *wrapper, void **orig)
{
    if (!mi || !wrapper) return -1;
    uintptr_t page = (uintptr_t)mi & ~(uintptr_t)0xFFF;
    tt_log(@"ptrhook: mi=%p page=%p orig=%p", mi, (void *)page, *(void **)mi);
    int r = mprotect((void *)page, 0x4000, PROT_READ | PROT_WRITE);
    tt_log(@"ptrhook: mprotect(data)=%d", r);
    if (r != 0) return -2;
    *orig = *(void **)mi;
    *(void **)mi = wrapper;
    mprotect((void *)page, 0x4000, PROT_READ);
    tt_log(@"ptrhook: 写入完成");
    return 0;
}

static void aa_apply(void);



// pitch 模式: 0 up(+89) 1 zero(+1) 2 down(-89) 3 random 4 custom
static int   g_pitch_mode   = 2;
static float g_pitch_custom = -89.0f;   // -89..89
static float g_rand_speed   = 120.0f;   // deg/s
static float g_rand_cur     = -89.0f;

// yaw 模式: 0 static 1 back 2 jitter 3 spin
static int   g_yaw_mode   = 1;
static float g_jit_base   = 90.0f;      // -180..180
static float g_jit_speed  = 180.0f;     // deg/s
static float g_jit_phase  = 0.0f;
static float g_spin_speed = 360.0f;     // deg/s
static float g_spin_phase = 0.0f;
static int   g_aa_on      = 0;
static double g_aa_last   = 0;

static void *g_lpc = NULL;
static double g_lpcAt = 0;

static void *obj_field(void *inst, void *cls, NSString *name)
{
    if (!inst || !cls || !p_field_find || !p_field_get) return NULL;
    void *f = p_field_find(cls, [name UTF8String]);
    if (!f) return NULL;
    void *out = NULL;
    p_field_get(inst, f, &out);
    return out;
}

static int bool_field(void *inst, void *cls, NSString *name)
{
    if (!inst || !cls || !p_field_find || !p_field_get) return 0;
    void *f = p_field_find(cls, [name UTF8String]);
    if (!f) return 0;
    uint8_t b = 0;
    p_field_get(inst, f, &b);
    return b ? 1 : 0;
}

static void *transform_of(void *go)
{
    if (!go) return NULL;
    void *k = p_object_get_class ? p_object_get_class(go) : NULL;
    if (!k) return NULL;
    void *m = method_inherited(k, "get_transform", 0);
    if (!m) return NULL;
    void *exc = NULL;
    return p_invoke(m, go, NULL, &exc);
}

static void *local_controller(void)
{
    double now = [NSDate date].timeIntervalSince1970;
    if (g_lpc && now - g_lpcAt < 5) return g_lpc;
    g_lpc = NULL;
    void *arr = find_objects_of_type(cPlayerController);
    if (!arr || !p_array_len) return NULL;
    int n = (int)p_array_len(arr);
    if (n <= 0 || n > 64) return NULL;
    void **elems = (void **)((uint8_t *)arr + 0x20);
    for (int i = 0; i < n; i++) {
        void *pc = elems[i];
        if (!pc) continue;
        void *k = p_object_get_class ? p_object_get_class(pc) : cPlayerController;
        void *pl = obj_field(pc, k, @"_player");
        if (!pl) continue;
        void *plk = p_object_get_class ? p_object_get_class(pl) : NULL;
        if (!plk) continue;
        if (bool_field(pl, plk, @"IsLocal")) {
            g_lpc = pc; g_lpcAt = now;
            return pc;
        }
    }
    return NULL;
}


static void *tr_root(void *tr)
{
    if (!tr) return NULL;
    void *k = p_object_get_class ? p_object_get_class(tr) : NULL;
    void *m = method_inherited(k, "get_root", 0);
    if (!m) return tr;
    void *exc = NULL;
    void *r = p_invoke(m, tr, NULL, &exc);
    return (exc || !r) ? tr : r;
}

static const char *class_of(void *obj)
{
    if (!obj || !p_object_get_class || !p_class_name) return "?";
    void *k = p_object_get_class(obj);
    return k ? p_class_name(k) : "?";
}

// 本地玩家的 PlayerSkeleton 组件
static void *local_skeleton(void *lpcRoot)
{
    if (!cSkeleton) return NULL;
    void *arr = find_objects_of_type(cSkeleton);
    if (!arr || !p_array_len) return NULL;
    int n = (int)p_array_len(arr);
    if (n <= 0 || n > 64) return NULL;
    void **elems = (void **)((uint8_t *)arr + 0x20);
    for (int i = 0; i < n; i++) {
        void *sk = elems[i];
        if (!sk) continue;
        void *tr = transform_of(sk);
        if (!tr) continue;
        void *root = tr_root(tr);
        if (lpcRoot && root == lpcRoot) return sk;
    }
    return NULL;
}

static void *find_by_skel(void *cls, void *skel)
{
    if (!cls || !skel) return NULL;
    void *arr = find_objects_of_type(cls);
    if (!arr || !p_array_len) return NULL;
    int n = (int)p_array_len(arr);
    if (n <= 0 || n > 64) return NULL;
    void **elems = (void **)((uint8_t *)arr + 0x20);
    for (int i = 0; i < n; i++) {
        void *o = elems[i];
        if (!o) continue;
        void *sk = obj_field(o, cls, @"_skeleton");
        if (sk == skel) return o;
    }
    return NULL;
}

static void *local_netbody(void *skel, void *rootTr)
{
    if (!cNetBody || !skel) return NULL;
    void *arr = find_objects_of_type(cNetBody);
    if (!arr || !p_array_len) return NULL;
    int n = (int)p_array_len(arr);
    if (n <= 0 || n > 64) return NULL;
    void **elems = (void **)((uint8_t *)arr + 0x20);
    void *fallback = NULL;
    for (int i = 0; i < n; i++) {
        void *nb = elems[i];
        if (!nb) continue;
        void *sk = obj_field(nb, cNetBody, @"_skeleton");
        if (!sk) continue;
        if (sk == skel) return nb;
        if (!fallback) {
            void *tr = transform_of(sk);
            if (tr && rootTr && tr_root(tr) == rootTr) fallback = nb;
        }
    }
    static int once = 0;
    if (!once) { tt_log(@"netbody count=%d skel=%p root=%p fallback=%p", n, skel, rootTr, fallback); once = 1; }
    return fallback;
}

// 读四元数
static int get_quat(void *tr, float q[4])
{
    void *k = p_object_get_class ? p_object_get_class(tr) : NULL;
    void *m = method_inherited(k, "get_localRotation_Injected", 1);
    if (!m) return 0;
    q[0] = 0; q[1] = 0; q[2] = 0; q[3] = 1;
    void *a[1] = { q };
    void *exc = NULL;
    p_invoke(m, tr, a, &exc);
    return exc ? 0 : 1;
}

static int set_quat(void *tr, const float q[4])
{
    void *k = p_object_get_class ? p_object_get_class(tr) : NULL;
    void *m = method_inherited(k, "set_localRotation_Injected", 1);
    if (!m) return 0;
    float v[4] = { q[0], q[1], q[2], q[3] };
    void *a[1] = { v };
    void *exc = NULL;
    p_invoke(m, tr, a, &exc);
    return exc ? 0 : 1;
}

static void tp_node_store(void *obj, int idx)
{
    if (!obj || idx < 0 || idx > 2) return;
    void *tr = transform_of(obj);
    if (!tr) return;
    g_tpNodes[idx] = tr;
    void *trk = p_object_get_class ? p_object_get_class(tr) : NULL;
    void *getp = method_inherited(trk, "get_localPosition_Injected", 1);
    if (getp) {
        float cur[3] = {0,0,0};
        void *a[1] = { cur };
        void *exc = NULL;
        p_invoke(getp, tr, a, &exc);
        if (!exc) { g_tpOrig[idx][0]=cur[0]; g_tpOrig[idx][1]=cur[1]; g_tpOrig[idx][2]=cur[2]; }
    }
    void *setp = method_inherited(trk, "set_localPosition_Injected", 1);
    if (setp) {
        float pos[3] = { g_tpOrig[idx][0], g_tpOrig[idx][1] + 0.15f, g_tpOrig[idx][2] - g_tp_dist };
        void *a[1] = { pos };
        void *exc = NULL;
        p_invoke(setp, tr, a, &exc);
    }
}

static void tp_shift_obj(void *obj) { (void)obj; }

static void tp_apply(void)
{
    if (!g_tp_on) return;
    void *pc = local_controller();
    if (!pc) return;
    void *k = p_object_get_class ? p_object_get_class(pc) : NULL;
    void *holder = obj_field(pc, k, @"_mainCameraHolder");
    void *cam    = obj_field(pc, k, @"_mainCamera");
    void *fps    = obj_field(pc, k, @"_fpsCamera");

    static int logged = 0;
    if (!logged) {
        int cEn = -1, fEn = -1;
        if (cam) {
            void *ck = p_object_get_class(cam);
            void *m = method_inherited(ck, "get_enabled", 0);
            if (m) { BOOL ok = NO; int v = invoke_int(m, cam, &ok); if (ok) cEn = v; }
        }
        if (fps) {
            void *fk = p_object_get_class(fps);
            void *m = method_inherited(fk, "get_enabled", 0);
            if (m) { BOOL ok = NO; int v = invoke_int(m, fps, &ok); if (ok) fEn = v; }
        }
        tt_log(@"tp nodes holder=%s cam=%s(en=%d) fps=%s(en=%d)",
               class_of(holder), class_of(cam), cEn, class_of(fps), fEn);
        // 每个相机自己的 transform 也打出来
        void *ctr = transform_of(cam), *ftr = transform_of(fps);
        tt_log(@"tp transforms cam=%p fps=%p camParent=%s", ctr, ftr, class_of(ctr));
        logged = 1;
    }
    // 身体可见：用 FirstPersonBody.SetVisible（与付费 dylib 一致），不 disable 组件
    if (!g_fpBody) g_fpBody = find_by_skel(cFPBody, g_skelInst);
    if (g_fpBody) {
        void *fk = p_object_get_class ? p_object_get_class(g_fpBody) : cFPBody;
        void *vis = method_inherited(fk, "SetVisible", 1);
        if (vis) {
            uint8_t on = 1;
            void *va[1] = { &on };
            void *exc = NULL;
            p_invoke(vis, g_fpBody, va, &exc);
        }
    }

    // 相机位移（可逆）
    if (!g_tpSaved) {
        tp_node_store(holder, 0);
        tp_node_store(cam, 1);
        tp_node_store(fps, 2);
        g_tpSaved = 1;
        tt_log(@"tp saved orig nodes=%p/%p/%p", g_tpNodes[0], g_tpNodes[1], g_tpNodes[2]);
    } else {
        for (int i = 0; i < 3; i++) {
            void *tr = g_tpNodes[i];
            if (!tr) continue;
            void *trk = p_object_get_class ? p_object_get_class(tr) : NULL;
            void *setp = method_inherited(trk, "set_localPosition_Injected", 1);
            if (!setp) continue;
            float pos[3] = { g_tpOrig[i][0], g_tpOrig[i][1] + 0.15f, g_tpOrig[i][2] - g_tp_dist };
            void *a[1] = { pos };
            void *exc = NULL;
            p_invoke(setp, tr, a, &exc);
        }
    }

    if (!g_camMove && cCamMove) {
        void *arr = find_objects_of_type(cCamMove);
        if (arr && p_array_len && p_array_len(arr) > 0)
            g_camMove = ((void **)((uint8_t *)arr + 0x20))[0];
        if (g_camMove) {
            tt_log(@"cammove=%p", g_camMove);
            static int mlog = 0;
            if (!mlog && p_field_find && p_field_get) {
                int mode = -999;
                void *fm = p_field_find(cCamMove, "mode");
                if (fm) p_field_get(g_camMove, fm, &mode);
                float dist = -1.0f;
                void *fd = p_field_find(cCamMove, "maxCameraDistance");
                if (fd) p_field_get(g_camMove, fd, &dist);
                float pyaw = 0.0f, ppitch = 0.0f;
                void *fy = p_field_find(cCamMove, "yaw");
                if (fy) p_field_get(g_camMove, fy, &pyaw);
                void *fp2 = p_field_find(cCamMove, "pitch");
                if (fp2) p_field_get(g_camMove, fp2, &ppitch);
                tt_log(@"tp mode=%d dist=%.2f yaw=%.1f pitch=%.1f", mode, dist, pyaw, ppitch);
                mlog = 1;
            }
        }
    }
    if (g_camMove && p_field_find && p_field_set) {
        void *f = p_field_find(cCamMove, "maxCameraDistance");
        if (f) {
            float d = g_tp_dist;
            p_field_set(g_camMove, f, &d);
        }
    }
}

// 四元数乘法 a*b
static void qmul(const float a[4], const float b[4], float out[4])
{
    float ax=a[0], ay=a[1], az=a[2], aw=a[3];
    float bx=b[0], by=b[1], bz=b[2], bw=b[3];
    out[0] = aw*bx + ax*bw + ay*bz - az*by;
    out[1] = aw*by - ax*bz + ay*bw + az*bx;
    out[2] = aw*bz + ax*by - ay*bx + az*bw;
    out[3] = aw*bw - ax*bx - ay*by - az*bz;
}

static float yaw_of_quat(const float q[4])
{
    float x=q[0], y=q[1], z=q[2], w=q[3];
    return atan2f(2.0f*(w*y + x*z), 1.0f - 2.0f*(y*y + z*z)) * 180.0f / (float)M_PI;
}

static float pitch_value(double dt)
{
    switch (g_pitch_mode) {
        case 0: return 89.0f;
        case 1: return 1.0f;
        case 2: return -89.0f;
        case 3: {
            g_rand_cur += g_rand_speed * (float)dt;
            if (g_rand_cur > 89.0f) g_rand_cur = -89.0f;
            return g_rand_cur;
        }
        default: {
            float v = g_pitch_custom;
            if (v > 89.0f) v = 89.0f;
            if (v < -89.0f) v = -89.0f;
            return v;
        }
    }
}

static float yaw_offset(double dt)
{
    switch (g_yaw_mode) {
        case 0: return 180.0f;                 // 静止：背对镜头
        case 1: return 0.0f;                   // back：正对镜头
        case 2: {                              // jitter：基准角 + 正弦抖动
            g_jit_phase += g_jit_speed * (float)dt;
            if (g_jit_phase > 3600.0f) g_jit_phase -= 3600.0f;
            float amp = 35.0f;
            return g_jit_base + amp * sinf(g_jit_phase * (float)M_PI / 180.0f);
        }
        default: {                             // 旋转
            g_spin_phase += g_spin_speed * (float)dt;
            if (g_spin_phase > 3600.0f) g_spin_phase -= 3600.0f;
            return g_spin_phase;
        }
    }
}



// ============================================================
// 内联 hook（4 字节 B 跳转，最小足迹）
// ============================================================
static void *g_yawFieldCur = NULL;
static int  g_hookYawOk = 0;
static int  g_hookTried = 0;

static void capture_unity_image(void)
{
    if (g_unityHdr) return;
    uint32_t n = _dyld_image_count();
    for (uint32_t i = 0; i < n; i++) {
        const char *nm = _dyld_get_image_name(i);
        if (!nm) continue;
        if (strstr(nm, "UnityFramework")) {
            g_unityHdr = (void *)_dyld_get_image_header(i);
            g_unitySlide = _dyld_get_image_vmaddr_slide(i);
            tt_log(@"unity image hdr=%p slide=%#lx", g_unityHdr, (long)g_unitySlide);
            return;
        }
    }
}

static int in_unity_text(void *p)
{
    if (!g_unityHdr || !p) return 0;
    uint32_t magic = *(uint32_t *)g_unityHdr;
    if (magic != 0xfeedfacf) return 0;
    uint32_t ncmds = *(uint32_t *)((uint8_t *)g_unityHdr + 16);
    uint8_t *q = (uint8_t *)g_unityHdr + 32;
    for (uint32_t i = 0; i < ncmds && i < 200; i++) {
        uint32_t cmd = *(uint32_t *)q;
        uint32_t size = *(uint32_t *)(q + 4);
        if (size < 8) break;
        if (cmd == 0x19) {
            const char *seg = (const char *)(q + 8);
            if (seg[0] == '_' && seg[1] == '_' && seg[2] == 'T') {
                uint64_t vmaddr = *(uint64_t *)(q + 24);
                uint64_t filesize = *(uint64_t *)(q + 48);
                uintptr_t lo = (uintptr_t)(vmaddr + g_unitySlide);
                uintptr_t hi = lo + filesize;
                uintptr_t v = (uintptr_t)p;
                static int rl = 0;
                if (!rl) { tt_log(@"__TEXT range %#lx - %#lx", (unsigned long)lo, (unsigned long)hi); rl = 1; }
                return (v >= lo && v < hi);
            }
        }
        q += size;
    }
    return 0;
}



static int install_b_hook(void *target, void *repl)
{
    if (!target || !repl) return -1;
    int64_t d = (int64_t)((uintptr_t)repl - (uintptr_t)target);
    if ((d & 3) != 0) return -2;
    if (d > (1LL << 27) - 1 || d < -(1LL << 27)) return -3;   // B 只有 ±128MB
    uintptr_t page = (uintptr_t)target & ~(uintptr_t)0xFFF;
    if (mprotect((void *)page, 0x4000, PROT_READ | PROT_WRITE) != 0) return -4;
    uint32_t imm = ((uint32_t)(d >> 2)) & 0x03FFFFFFu;
    uint32_t ins = 0x14000000u | imm;
    *(uint32_t *)target = ins;
    __builtin___clear_cache((char *)target, (char *)target + 4);
    mprotect((void *)page, 0x4000, PROT_READ | PROT_EXEC);
    return 0;
}

// 被 hook 的 get_Yaw 替身：返回 基准 + AA 偏移
static float fake_yaw(void *self)
{
    float base = 0.0f;
    if (p_field_get && g_yawFieldCur) p_field_get(self, g_yawFieldCur, &base);
    // 只改本地自己，别的玩家原样返回
    if (self == g_netBody) return base + yaw_offset(0.03);
    return base;
}

static int g_hookAttempts = 0;

static void aa_try_hook(void)
{
    if (g_hookYawOk) return;
    if (g_hookAttempts >= 30) return;
    g_hookAttempts++;
    g_hookTried = 1;
    capture_unity_image();
    dump_methods();
    try_shoot_hook();
    try_fire_hook();
    if (!g_unityHdr) { tt_log(@"hook: 找不到 UnityFramework 镜像"); return; }
    if (!cNetBody) { tt_log(@"hook: 无 NetBody 类"); return; }

    g_yawFieldCur = p_field_find(cNetBody, "_yaw");
    void *mi = p_method_find(cNetBody, "get_Yaw", 0);
    if (!mi) { tt_log(@"hook: 找不到 get_Yaw"); return; }
    // 先调用一次：IL2CPP 是懒编译，没调用过 methodPointer 是 NULL
    if (g_netBody && p_invoke) {
        void *exc = NULL;
        p_invoke(mi, g_netBody, NULL, &exc);
    }
    void *fp = method_native(mi);
    tt_log(@"hook#%d get_Yaw mi=%p native=%p yawField=%p", g_hookAttempts, mi, fp, g_yawFieldCur);
    if (!fp) { tt_log(@"hook: native 指针不在 __TEXT"); return; }

    int rc = install_b_hook(fp, (void *)fake_yaw);
    tt_log(@"hook: install rc=%d", rc);
    if (rc == 0) g_hookYawOk = 1;
}


// ============================================================
// Trampoline hook：钩每帧回调，在游戏更新之后再写相机/姿态
// ============================================================
static void *g_tramp    = NULL;
static int   g_frameOk  = 0;
static int   g_frameN   = 0;
static void *g_lateTarget = NULL;

static int ins_is_pcrel(uint32_t i)
{
    if ((i & 0x7C000000u) == 0x14000000u) return 1;   // B
    if ((i & 0x7C000000u) == 0x94000000u) return 1;   // BL
    if ((i & 0x1F000000u) == 0x10000000u) return 1;   // ADR/ADRP
    if ((i & 0x3B000000u) == 0x18000000u) return 1;   // LDR literal
    return 0;
}


static int install_trampoline(void *target, void *wrapper, void **outTramp)
{
    if (!target || !wrapper || !outTramp) return -1;
    uint32_t *t = (uint32_t *)target;
    for (int i = 0; i < 4; i++) if (ins_is_pcrel(t[i])) return -5;

    // 可执行缓冲
    void *mem = mmap(NULL, 4096, PROT_READ | PROT_WRITE,
                     MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    tt_log(@"hook: mmap=%p", mem);
    if (mem == MAP_FAILED || !mem) return -6;
    uint32_t *tr = (uint32_t *)mem;
    for (int i = 0; i < 4; i++) tr[i] = t[i];

    uint8_t *p = (uint8_t *)mem + 16;
    uint32_t *w = (uint32_t *)p;
    w[0] = 0x58000050u;                 // LDR x16, #8
    w[1] = 0xD61F0200u;                 // BR  x16
    *(uint64_t *)(p + 8) = (uint64_t)((uintptr_t)target + 16);

    int r1 = mprotect(mem, 4096, PROT_READ | PROT_EXEC);
    tt_log(@"hook: mprotect(tramp)=%d", r1);
    if (r1 != 0) { munmap(mem, 4096); return -7; }
    __builtin___clear_cache((char *)mem, (char *)mem + 32);

    // 打目标
    uintptr_t page = (uintptr_t)target & ~(uintptr_t)0xFFF;
    int r2 = mprotect((void *)page, 0x4000, PROT_READ | PROT_WRITE);
    tt_log(@"hook: mprotect(text page=%p)=%d", (void *)page, r2);
    if (r2 != 0) return -4;
    if (g_dryRun) {
        tt_log(@"hook: 演练模式，不写目标（可写）");
        mprotect((void *)page, 0x4000, PROT_READ | PROT_EXEC);
        *outTramp = NULL;
        return -9;
    }
    t[0] = 0x58000050u;
    t[1] = 0xD61F0200u;
    *(uint64_t *)((uint8_t *)target + 8) = (uint64_t)(uintptr_t)wrapper;
    __builtin___clear_cache((char *)target, (char *)target + 16);
    mprotect((void *)page, 0x4000, PROT_READ | PROT_EXEC);

    *outTramp = mem;
    return 0;
}

static void late_probe(void *self)
{
    if (g_tramp) ((void (*)(void *))g_tramp)(self);
    g_frameN++;

    static double last = 0;
    double now = [NSDate date].timeIntervalSince1970;
    if (now - last < 0.03) return;
    last = now;
    if (g_aa_on) aa_apply();
}

static void try_late_hook(void)
{
    if (g_frameOk) return;
    static int tries = 0;
    if (tries++ > 40) return;
    if (!cFPSCamera) { return; }
    void *mi = p_method_find(cFPSCamera, "LateUpdate", 0);
    if (!mi) mi = p_method_find(cFPSCamera, "Update", 0);
    if (!mi) mi = p_method_find(cFPSCamera, "Start", 0);
    if (!mi) { if (tries == 1) tt_log(@"hook2: 无 LateUpdate/Update"); return; }
    void *fp = method_native(mi);
    if (!fp) { if (tries == 5) tt_log(@"hook2: native 仍为 0"); return; }
    int rc = install_trampoline(fp, (void *)late_probe, &g_tramp);
    tt_log(@"hook2: LateUpdate target=%p rc=%d tramp=%p", fp, rc, g_tramp);
    if (rc == 0) { g_frameOk = 1; g_lateTarget = fp; }
}


// ============================================================
// 网络 AA：在 PlayerNetwork::Write 之前把 yaw/pitch 换成假值，
// 写包后立刻还原 -> 别人看到 AA，自己视野不受影响
// ============================================================
static void *g_netWriteTramp = NULL;
static int   g_netWriteOk = 0;
static int   g_netWriteTried = 0;
static void *g_fYaw = NULL, *g_fPitch = NULL;

static void *ensure_cam_move(void)
{
    if (g_camMove) return g_camMove;
    if (!cCamMove) return NULL;
    void *arr = find_objects_of_type(cCamMove);
    if (arr && p_array_len && p_array_len(arr) > 0)
        g_camMove = ((void **)((uint8_t *)arr + 0x20))[0];
    if (g_camMove) tt_log(@"cammove(local)=%p", g_camMove);
    return g_camMove;
}

static void net_write_probe(void *self, void *stream)
{
    void *cm = g_camMove;
    float yaw0 = 0.0f, pitch0 = 0.0f;
    BOOL swapped = NO;

    if (g_aa_on && cm && g_fYaw && g_fPitch && p_field_get && p_field_set) {
        p_field_get(cm, g_fYaw, &yaw0);
        p_field_get(cm, g_fPitch, &pitch0);
        float ny = yaw0 + yaw_offset(0.05);
        float np = pitch_value(0.05);
        if (ny > 180.0f)  ny -= 360.0f;
        if (ny < -180.0f) ny += 360.0f;
        if (np >  89.0f)  np =  89.0f;
        if (np < -89.0f)  np = -89.0f;
        p_field_set(cm, g_fYaw, &ny);
        p_field_set(cm, g_fPitch, &np);
        swapped = YES;
    }

    if (g_netWriteTramp) ((void (*)(void *, void *))g_netWriteTramp)(self, stream);

    if (swapped) {
        p_field_set(cm, g_fYaw, &yaw0);
        p_field_set(cm, g_fPitch, &pitch0);
    }
}

static void try_net_hook(void)
{
    if (g_netWriteOk || g_netWriteTried >= 30) return;
    g_netWriteTried++;
    ensure_cam_move();
    if (!cPlayerNetwork || !g_camMove) return;
    if (!g_fYaw)  g_fYaw  = p_field_find(cCamMove, "yaw");
    if (!g_fPitch) g_fPitch = p_field_find(cCamMove, "pitch");
    if (!g_fYaw || !g_fPitch) { if (g_netWriteTried == 1) tt_log(@"net: 缺 yaw/pitch 字段"); return; }

    void *mi = p_method_find(cPlayerNetwork, "Write", 1);
    if (!mi) { if (g_netWriteTried == 1) tt_log(@"net: 无 Write(1)"); return; }
    void *fp = method_native(mi);
    if (!fp) { if (g_netWriteTried == 5) tt_log(@"net: Write native=0"); return; }

    int rc = install_trampoline(fp, (void *)net_write_probe, &g_netWriteTramp);
    tt_log(@"net: Write target=%p rc=%d tramp=%p", fp, rc, g_netWriteTramp);
    if (rc == 0) g_netWriteOk = 1;
}

static void aa_apply(void)
{
    if (!g_aa_on) return;
    ensure_cam_move();
    double now = [NSDate date].timeIntervalSince1970;
    double dt = (g_aa_last > 0) ? (now - g_aa_last) : 0.03;
    if (dt > 0.2) dt = 0.03;
    g_aa_last = now;

    void *pc = local_controller();
    if (!pc) return;
    void *pctr = transform_of(pc);
    void *pctrRoot = tr_root(pctr);

    if (!g_skelInst || (now - g_skelAt) > 10.0) {
        void *s2 = local_skeleton(pctrRoot);
        if (s2) { g_skelInst = s2; g_skelAt = now; g_skelTr = NULL; g_headTr = NULL; }
    }
    if (!g_skelInst) return;
    void *skCls = p_object_get_class ? p_object_get_class(g_skelInst) : cSkeleton;

    // yaw 节点：骨架组件自身的 Transform（模型根，之前验证有效）
    if (!g_skelTr) g_skelTr = transform_of(g_skelInst);
    // pitch 节点：_headBone（是 Rigidbody，取它的 Transform 就是头骨）
    if (!g_headTr) {
        void *headObj = obj_field(g_skelInst, skCls, @"_headBone");
        g_headTr = transform_of(headObj);
    }

    static int logged = 0;
    if (!logged) {
        void *headObj = obj_field(g_skelInst, skCls, @"_headBone");
        void *bodyObj = obj_field(g_skelInst, skCls, @"_body");
        tt_log(@"aa skel=%p root=%p head=%p(%s) body=%s",
               g_skelInst, g_skelTr, g_headTr,
               class_of(headObj), class_of(bodyObj));
        logged = 1;
    }

    if (!g_origValid) {
        if (g_skelTr) get_quat(g_skelTr, g_bodyOrig);
        if (g_headTr) get_quat(g_headTr, g_headOrig);
        g_origValid = 1;
        tt_log(@"aa originals cached body=%d head=%d", g_skelTr != NULL, g_headTr != NULL);
    }

    // ---- 优先：写 NetBody 的 _yaw / _pitch（这是同步给别人的权威值）----
    // 不做网络同步：AA 仅本地可见（避免发包异常）
    // 本地玩家没有 NetBody（那是远端身体），只用本地骨骼，保证第三人称看得到
    g_netBody = NULL;
    if (0 && g_netBody && p_field_find && p_field_set) {
        void *fYaw = p_field_find(cNetBody, "_yaw");
        void *fPit = p_field_find(cNetBody, "_pitch");
        if (fYaw || fPit) {
            static int lb = 0;
            if (lb == 0) {
                tt_log(@"aa netbody=%p yawField=%p pitchField=%p", g_netBody, fYaw, fPit);
                lb = 1;
            }
            if (!g_netOrigValid) {
                float v = 0;
                if (fYaw) { p_field_get(g_netBody, fYaw, &v); g_netYawOrig = v; }
                if (fPit) { p_field_get(g_netBody, fPit, &v); g_netPitchOrig = v; }
                g_netOrigValid = 1;
                tt_log(@"netbody originals yaw=%.1f pitch=%.1f", g_netYawOrig, g_netPitchOrig);
            }
            float baseYaw = g_netYawOrig;
            if (fYaw && !g_hookYawOk) {
                float y = baseYaw + yaw_offset(dt);
                p_field_set(g_netBody, fYaw, &y);
            }
            // pitch：头骨全角度 + 胸腔轻微弯曲（模拟真人低头时的上半身前倾）
            float pv = pitch_value(dt);
            void *headObj = obj_field(g_netBody, cNetBody, @"_head");
            void *headTr = transform_of(headObj);
            g_netHeadTr = headTr;

            if (!g_chestTr) {
                void *chObj = obj_field(g_skelInst, skCls, @"_chestBone");
                g_chestTr = transform_of(chObj);
            }
            static int hl = 0;
            if (!hl) {
                tt_log(@"netbody head=%p(%s) chest=%p", headTr, class_of(headObj), g_chestTr);
                hl = 1;
            }

            if (headTr) {
                if (!g_headOrigValid2) { get_quat(headTr, g_netHeadOrig); g_headOrigValid2 = 1; }
                float pi = (-pv) * 0.5f * (float)M_PI / 180.0f;
                float qx[4] = { sinf(pi), 0.0f, 0.0f, cosf(pi) };
                float q[4];
                qmul(g_netHeadOrig, qx, q);
                set_quat(headTr, q);
            }
            if (g_chestTr) {
                if (!g_chestOrigValid) { get_quat(g_chestTr, g_chestOrig); g_chestOrigValid = 1; }
                float pi = (-pv * 0.25f) * 0.5f * (float)M_PI / 180.0f;
                float qx[4] = { sinf(pi), 0.0f, 0.0f, cosf(pi) };
                float q[4];
                qmul(g_chestOrig, qx, q);
                set_quat(g_chestTr, q);
            }
            if (!headTr && fPit) {
                float pi = pitch_value(dt);
                p_field_set(g_netBody, fPit, &pi);
            }
            // 已经写到同步值，模型姿态由游戏自己的 Pose 管线驱动，不再手动转骨骼
            g_origValid = 1;
            return;
        }
    }

    // ---- YAW + PITCH 都作用在模型根（遁地式俯仰，本地可见）----
    if (g_skelTr) {
        float baseYaw = yaw_of_quat(g_bodyOrig);
        float yaw = baseYaw + yaw_offset(dt);
        float pv  = pitch_value(dt);
        float halfY = yaw * 0.5f * (float)M_PI / 180.0f;
        float halfX = (-pv) * 0.5f * (float)M_PI / 180.0f;
        float qy[4] = { 0.0f, sinf(halfY), 0.0f, cosf(halfY) };
        float qx[4] = { sinf(halfX), 0.0f, 0.0f, cosf(halfX) };
        float q[4];
        qmul(qy, qx, q);
        set_quat(g_skelTr, q);
    }
}

static void tp_restore(void)
{
    if (g_fpBody) {
        void *fk = p_object_get_class ? p_object_get_class(g_fpBody) : cFPBody;
        void *vis = method_inherited(fk, "SetVisible", 1);
        if (vis) {
            uint8_t off = 0;
            void *va[1] = { &off };
            void *exc = NULL;
            p_invoke(vis, g_fpBody, va, &exc);
        }
    }
    for (int i = 0; i < 3; i++) {
        void *tr = g_tpNodes[i];
        if (!tr) continue;
        void *trk = p_object_get_class ? p_object_get_class(tr) : NULL;
        void *setp = method_inherited(trk, "set_localPosition_Injected", 1);
        if (!setp) continue;
        float pos[3] = { g_tpOrig[i][0], g_tpOrig[i][1], g_tpOrig[i][2] };
        void *a[1] = { pos };
        void *exc = NULL;
        p_invoke(setp, tr, a, &exc);
    }
    g_tpSaved = 0;

}

static void aa_restore(void)
{
    if (g_skelTr) set_quat(g_skelTr, g_bodyOrig);
    if (g_headTr) set_quat(g_headTr, g_headOrig);
    if (0 && g_netBody && p_field_find && p_field_set) {
        void *fYaw = p_field_find(cNetBody, "_yaw");
        void *fPit = p_field_find(cNetBody, "_pitch");
        if (fYaw) { float v = g_netYawOrig; p_field_set(g_netBody, fYaw, &v); }
        if (fPit) { float v = g_netPitchOrig; p_field_set(g_netBody, fPit, &v); }
    }
    if (g_netHeadTr && g_headOrigValid2) set_quat(g_netHeadTr, g_netHeadOrig);
    if (g_chestTr && g_chestOrigValid) set_quat(g_chestTr, g_chestOrig);
    g_chestOrigValid = 0;
    g_headOrigValid2 = 0;
    g_origValid = 0;
    g_netOrigValid = 0;
}

// ============================================================
// 循环
// ============================================================
static NSString *next_line(void)
{
    pthread_mutex_lock(&g_mutex);
    NSString *s = nil;
    if (g_lines.count) {
        s = g_lines[g_lineIndex % (int)g_lines.count];
        g_lineIndex = (g_lineIndex + 1) % (int)g_lines.count;
    }
    pthread_mutex_unlock(&g_mutex);
    return s;
}
static BOOL chat_cooling(void)
{
    if (!g_rt_ready || !cChatManager) return NO;
    void *inst = chat_instance();
    if (!inst) return NO;
    void *m = p_method_find(cChatManager, "get_IsCoolingDown", 0);
    if (!m) return NO;
    BOOL ok = NO;
    int v = invoke_int(m, inst, &ok);
    return (ok && v);
}

static void fire_taunt(BOOL forced)
{
    if (!forced && !g_enabled) return;
    double t = [NSDate date].timeIntervalSince1970;
    if (t - g_lastSent < kCooldown) return;
    if (chat_cooling()) { tt_log(@"game cooling -> wait"); return; }
    g_lastSent = t;
    NSString *line = next_line();
    if (!line) { tt_log(@"无文本"); return; }
    tt_log(@"fire: %@", line);
    send_chat(line);
}

// ============================================================
// UI — Neverlose 风格大面板
// ============================================================
@class CFTTOverlay;

static CFTTOverlay *g_overlay = nil;
static UIViewController *g_hostVC = nil;

@interface CFTTOverlay : UIView <UIDocumentPickerDelegate, UITextFieldDelegate>
{
    UIButton     *_bubble;
    UIView       *_panel;
    UIView       *_header;
    UIView       *_nav;
    UIView       *_content;
    UIView       *_statusBar;
    UILabel      *_status;
    UIButton     *_closeBtn;

    UIView       *_pageMain;
    UIView       *_pageCloud;
    UIView       *_pageEmpty;

    UISwitch     *_sw;
    UILabel      *_curLabel;
    UIScrollView *_cfgScroll;

    UITextField  *_urlField;
    UITextView   *_preview;

    UIView       *_pageVisuals;
    UISwitch     *_espSw;
    UILabel      *_espInfo;
    UIView       *_espHost;
    NSMutableArray *_espViews;
    NSTimer      *_espTimer;
    UIView       *_pageMisc;
    UISwitch     *_tpSw;
    UISwitch     *_aaSw;
    NSTimer      *_combatTimer;
    CADisplayLink *_link;
    BOOL          _gBase;
    double        _gRoll0;
    double        _gPitch0;
    UIView       *_intro;
    UILabel      *_introCount;
    UILabel      *_introState;
    NSString     *_license;
    UILabel      *_licenseLabel;
    UITextField  *_keyField;
    UIButton     *_actBtn;
    UIView       *_gate;
    UILabel      *_gateLabel;
    UISwitch     *_nsSw;
    UISwitch     *_dtSw;
    UILabel      *_nsInd;
    UILabel      *_dtInd;
    CAShapeLayer *_dtRing;
    UIView       *_pageRage;
    UISwitch     *_rfSw;
    UISwitch     *_aimSw;
    UISwitch     *_ghSw;
    UISwitch     *_ghAutoSw;
    UISwitch     *_ghThrowSw;
    UIView       *_pageHelper;
    UILabel      *_ghLabel;
    NSMutableArray *_pitchBtns;
    NSMutableArray *_yawBtns;
    UISlider     *_slPitch;
    UISlider     *_slRand;
    UISlider     *_slJitBase;
    UISlider     *_slJitSpeed;
    UISlider     *_slSpin;
    UILabel      *_lbMisc;
    UIScrollView *_miscScroll;
    UIView       *_tpBox;
    UIView       *_pitchBox;
    UIView       *_yawBox;
    UISlider     *_slDist;
    UILabel      *_lbDist;

    int           _tab;
    CGPoint       _panelOrigin;
}
- (void)build;
- (void)togglePanel;
- (void)onNav:(UIButton *)b;
- (void)onSelectCfg:(UIButton *)b;
- (void)onToggle:(UISwitch *)s;
- (void)onTest;
- (void)onFake;
- (void)onReload;
- (void)onImport;
- (void)onFetch;
- (void)onUseCloud;
- (void)dragPanel:(UIPanGestureRecognizer *)p;
- (void)dragBubble:(UIPanGestureRecognizer *)p;
- (void)rebuildConfigList;

- (void)addRaindrops;
- (void)loadBubbleImage;
- (void)startGyro;
- (void)startIntro;
- (void)checkLicense;
- (void)onActivate;
- (void)onPaste;
- (void)onNsToggle:(UISwitch *)s;
- (void)onDtToggle:(UISwitch *)s;
- (void)updateIndicators;
- (void)onAimToggle:(UISwitch *)sw;
- (void)onGhToggle:(UISwitch *)sw;
- (void)onGhAutoToggle:(UISwitch *)sw;
- (void)onGhThrowToggle:(UISwitch *)sw;

- (void)onRfToggle:(UISwitch *)sw;

- (void)unlockUI:(BOOL)on;
- (void)pushHWID:(NSString *)key;
- (void)verifyKey:(NSString *)key;
- (NSString *)hwid;
- (void)applyGyro:(double)roll pitch:(double)pitch;
- (void)onEspToggle:(UISwitch *)s;
- (void)espRefresh;
- (void)onTpToggle:(UISwitch *)s;
- (void)onAaToggle:(UISwitch *)s;
- (void)combatTick;
- (void)startCombatTimer;
@property (nonatomic) BOOL panelHidden;
- (void)onLink:(CADisplayLink *)l;
- (void)onPitchMode:(UIButton *)b;
- (void)onYawMode:(UIButton *)b;
- (void)onSlider:(UISlider *)s;
- (void)refreshMisc;
- (UIButton *)btn:(NSString *)title frame:(CGRect)f target:(SEL)sel size:(CGFloat)fs;
@end

@implementation CFTTOverlay
- (void)setPanelHidden:(BOOL)h { _panel.hidden = h; }
- (BOOL)panelHidden { return _panel.hidden; }

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event
{
    if (_bubble && [_bubble pointInside:[self convertPoint:point toView:_bubble] withEvent:event]) return YES;
    if (_panel && !_panel.hidden &&
        [_panel pointInside:[self convertPoint:point toView:_panel] withEvent:event]) return YES;
    return NO;
}

- (UIButton *)btn:(NSString *)title frame:(CGRect)f target:(SEL)sel size:(CGFloat)fs
{
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.frame = f;
    [b setTitle:title forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:fs];
    b.backgroundColor = [UIColor colorWithRed:0.106 green:0.118 blue:0.153 alpha:1.0];
    b.layer.cornerRadius = 4;
    b.layer.borderWidth = 1;
    b.layer.borderColor = [UIColor colorWithRed:0.145 green:0.161 blue:0.204 alpha:1].CGColor;
    [b setTitleColor:[UIColor colorWithWhite:0.92 alpha:1] forState:UIControlStateNormal];
    [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)build
{
    self.backgroundColor = [UIColor clearColor];
    CGRect B = self.bounds;
    CGFloat pw = B.size.width * 0.86f; if (pw > 520) pw = 520;
    CGFloat ph = B.size.height * 0.66f; if (ph > 470) ph = 470;
    _panelOrigin = CGPointMake((B.size.width - pw) / 2.0, (B.size.height - ph) / 2.0);

    // ---- 悬浮球 ----
    // ESP 绘制层（在面板之下、悬浮球之上，不拦截触摸）
    _espHost = [[UIView alloc] initWithFrame:self.bounds];
    _espHost.backgroundColor = [UIColor clearColor];
    _espHost.userInteractionEnabled = NO;
    _espHost.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _espViews = [NSMutableArray array];
    for (int i = 0; i < ESP_MAX; i++) {
        UIView *bx = [[UIView alloc] initWithFrame:CGRectZero];
        bx.backgroundColor = [UIColor clearColor];
        bx.layer.borderWidth = 1.5;
        bx.layer.borderColor = [UIColor colorWithRed:0.95 green:0.2 blue:0.2 alpha:0.95].CGColor;
        bx.hidden = YES;
        [_espHost addSubview:bx];
        [_espViews addObject:bx];
    }
    [self addSubview:_espHost];

    _bubble = [UIButton buttonWithType:UIButtonTypeCustom];
    _bubble.frame = CGRectMake(14, B.size.height * 0.35, 48, 48);
    _bubble.layer.cornerRadius = 24;
    _bubble.backgroundColor = [UIColor colorWithRed:0.043 green:0.051 blue:0.071 alpha:0.88];
    _bubble.layer.borderWidth = 1.5;
    _bubble.layer.borderColor = [UIColor colorWithRed:0.424 green:0.604 blue:0.839 alpha:1].CGColor;
    [_bubble setTitle:@"VA" forState:UIControlStateNormal];
    _bubble.titleLabel.font = [UIFont boldSystemFontOfSize:13];
    [_bubble setTitleColor:[UIColor colorWithRed:0.424 green:0.604 blue:0.839 alpha:1] forState:UIControlStateNormal];
    _bubble.clipsToBounds = YES;
    _bubble.titleLabel.font = [UIFont boldSystemFontOfSize:13];
    [_bubble setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [_bubble addTarget:self action:@selector(togglePanel) forControlEvents:UIControlEventTouchUpInside];
    [self loadBubbleImage];
    UIPanGestureRecognizer *bpan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragBubble:)];
    [_bubble addGestureRecognizer:bpan];
    [self addSubview:_bubble];

    // 右侧指示器：NS 计数 + DT 充能环
    UIView *ind = [[UIView alloc] initWithFrame:CGRectMake(B.size.width - 54, B.size.height * 0.34, 46, 104)];
    ind.backgroundColor = [UIColor colorWithWhite:0.05 alpha:0.55];
    ind.layer.cornerRadius = 8;
    ind.layer.borderWidth = 1;
    ind.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.12].CGColor;
    ind.userInteractionEnabled = NO;
    [self addSubview:ind];

    _nsInd = [[UILabel alloc] initWithFrame:CGRectMake(2, 8, 42, 14)];
    _nsInd.text = @"NS (0)";
    _nsInd.textAlignment = NSTextAlignmentCenter;
    _nsInd.textColor = [UIColor colorWithWhite:0.9 alpha:1];
    _nsInd.font = [UIFont boldSystemFontOfSize:9];
    [ind addSubview:_nsInd];

    _dtInd = [[UILabel alloc] initWithFrame:CGRectMake(2, 24, 42, 14)];
    _dtInd.text = @"DT";
    _dtInd.textAlignment = NSTextAlignmentCenter;
    _dtInd.textColor = [UIColor colorWithWhite:0.9 alpha:1];
    _dtInd.font = [UIFont boldSystemFontOfSize:9];
    [ind addSubview:_dtInd];

    _dtRing = [CAShapeLayer layer];
    _dtRing.frame = CGRectMake(9, 46, 28, 28);
    _dtRing.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, 28, 28)].CGPath;
    _dtRing.strokeColor = [UIColor colorWithRed:0.424 green:0.604 blue:0.839 alpha:1].CGColor;
    _dtRing.fillColor = [UIColor clearColor].CGColor;
    _dtRing.lineWidth = 3.0;
    _dtRing.strokeEnd = 0.0;
    [ind.layer addSublayer:_dtRing];

    _ghLabel = [[UILabel alloc] initWithFrame:CGRectMake(10, B.size.height - 92, B.size.width - 20, 76)];
    _ghLabel.numberOfLines = 3;
    _ghLabel.font = [UIFont systemFontOfSize:11];
    _ghLabel.textColor = [UIColor colorWithWhite:0.92 alpha:0.9];
    _ghLabel.text = @"";
    _ghLabel.userInteractionEnabled = NO;
    [self addSubview:_ghLabel];
    _bubble.hidden = YES;

    // ---- 主面板 ----
    _panel = [[UIView alloc] initWithFrame:CGRectMake(_panelOrigin.x, _panelOrigin.y, pw, ph)];
    _panel.backgroundColor = [UIColor colorWithRed:0.10 green:0.13 blue:0.20 alpha:0.62];
    _panel.layer.cornerRadius = 22;
    _panel.layer.borderWidth = 1;
    _panel.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.22].CGColor;
    _panel.hidden = YES;
    _panel.clipsToBounds = YES;

    // 雨滴玻璃拟态：深色毛玻璃 + 高光描边
    UIBlurEffect *blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialLight];
    UIVisualEffectView *glass = [[UIVisualEffectView alloc] initWithEffect:blur];
    glass.frame = _panel.bounds;
    glass.layer.cornerRadius = 22;
    glass.clipsToBounds = YES;
    glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    glass.userInteractionEnabled = NO;
    [_panel insertSubview:glass atIndex:0];
    [self addSubview:_panel];

    // 顶栏
    _header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, pw, 34)];
    _header.backgroundColor = [UIColor colorWithRed:0.086 green:0.094 blue:0.122 alpha:1];
    [_panel addSubview:_header];

    UILabel *logo = [[UILabel alloc] initWithFrame:CGRectMake(12, 8, 180, 18)];
    logo.text = @"Valentino";
    logo.textColor = [UIColor colorWithRed:0.424 green:0.604 blue:0.839 alpha:1];
    logo.font = [UIFont boldSystemFontOfSize:14];
    [_header addSubview:logo];

    UILabel *ver = [[UILabel alloc] initWithFrame:CGRectMake(112, 11, 120, 14)];
    ver.text = @"";
    ver.textColor = [UIColor colorWithWhite:0.42 alpha:1];
    ver.font = [UIFont systemFontOfSize:9];
    [_header addSubview:ver];

    _closeBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    _closeBtn.frame = CGRectMake(pw - 36, 6, 26, 22);
    [_closeBtn setTitle:@"×" forState:UIControlStateNormal];
    [_closeBtn setTitleColor:[UIColor colorWithWhite:0.55 alpha:1] forState:UIControlStateNormal];
    [_closeBtn addTarget:self action:@selector(togglePanel) forControlEvents:UIControlEventTouchUpInside];
    [_header addSubview:_closeBtn];

    UIPanGestureRecognizer *hpan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragPanel:)];
    [_header addGestureRecognizer:hpan];

    UIView *sheen = [[UIView alloc] initWithFrame:CGRectMake(0, 0, pw, 1.2)];
    sheen.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.55];
    [_panel addSubview:sheen];

    UIView *accentLine = [[UIView alloc] initWithFrame:CGRectMake(0, 34, pw, 1.5)];
    accentLine.backgroundColor = [UIColor colorWithRed:0.424 green:0.604 blue:0.839 alpha:0.5];
    [_panel addSubview:accentLine];

    // 底栏
    _statusBar = [[UIView alloc] initWithFrame:CGRectMake(0, ph - 24, pw, 24)];
    _statusBar.backgroundColor = [UIColor colorWithRed:0.086 green:0.094 blue:0.122 alpha:1];
    [_panel addSubview:_statusBar];

    _status = [[UILabel alloc] initWithFrame:CGRectMake(10, 4, pw - 20, 16)];
    _status.textColor = [UIColor colorWithWhite:0.6 alpha:1];
    _status.font = [UIFont systemFontOfSize:9];
    _status.text = @"ready";
    [_statusBar addSubview:_status];

    // 左侧导航
    CGFloat navW = 104;
    CGFloat bodyY = 34, bodyH = ph - 34 - 24;
    _nav = [[UIView alloc] initWithFrame:CGRectMake(0, bodyY, navW, bodyH)];
    _nav.backgroundColor = [UIColor colorWithRed:0.075 green:0.082 blue:0.110 alpha:1];
    [_panel addSubview:_nav];

    NSArray *titles = @[@"TrashTalk", @"Cloud", @"Anti-Aim", @"Ragebot", @"Helper"];
    for (int i = 0; i < (int)titles.count; i++) {
        UIButton *t = [UIButton buttonWithType:UIButtonTypeSystem];
        t.frame = CGRectMake(0, i * 38 + 6, navW, 34);
        t.tag = i;
        [t setTitle:titles[i] forState:UIControlStateNormal];
        t.titleLabel.font = [UIFont boldSystemFontOfSize:10];
        t.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        t.contentEdgeInsets = UIEdgeInsetsMake(0, 12, 0, 0);
        if (i == 0 || i == 1) {
            [t setTitleColor:[UIColor colorWithWhite:0.9 alpha:1] forState:UIControlStateNormal];
            t.backgroundColor = (i == 0) ? [UIColor colorWithRed:0.424 green:0.604 blue:0.839 alpha:0.18]
                                         : [UIColor clearColor];
        } else {
            [t setTitleColor:[UIColor colorWithWhite:0.34 alpha:1] forState:UIControlStateNormal];
            t.backgroundColor = [UIColor clearColor];
        }
        [t addTarget:self action:@selector(onNav:) forControlEvents:UIControlEventTouchUpInside];
        [_nav addSubview:t];
    }
    _nav.hidden = YES;

    // 右侧内容
    CGFloat cw = pw - navW - 12;
    _content = [[UIView alloc] initWithFrame:CGRectMake(navW + 6, bodyY + 6, cw, bodyH - 12)];
    [_panel addSubview:_content];

    // --- TRASHTALK 页 ---
    _pageMain = [[UIView alloc] initWithFrame:CGRectMake(0, 0, cw, bodyH - 12)];
    [_content addSubview:_pageMain];

    _sw = [[UISwitch alloc] initWithFrame:CGRectMake(0, 0, 51, 31)];
    _sw.on = NO;
    _sw.onTintColor = [UIColor colorWithRed:0.424 green:0.604 blue:0.839 alpha:1];
    [_sw addTarget:self action:@selector(onToggle:) forControlEvents:UIControlEventValueChanged];
    [_pageMain addSubview:_sw];

    UILabel *sl = [[UILabel alloc] initWithFrame:CGRectMake(58, 6, 100, 18)];
    sl.text = @"启用";
    sl.textColor = [UIColor colorWithWhite:0.72 alpha:1];
    sl.font = [UIFont systemFontOfSize:11];
    [_pageMain addSubview:sl];

    _curLabel = [[UILabel alloc] initWithFrame:CGRectMake(cw - 150, 6, 150, 18)];
    _curLabel.textAlignment = NSTextAlignmentRight;
    _curLabel.textColor = [UIColor colorWithWhite:0.5 alpha:1];
    _curLabel.font = [UIFont systemFontOfSize:9];
    [_pageMain addSubview:_curLabel];

    UILabel *ct = [[UILabel alloc] initWithFrame:CGRectMake(0, 38, 80, 14)];
    ct.text = @"CONFIG";
    ct.textColor = [UIColor colorWithWhite:0.42 alpha:1];
    ct.font = [UIFont boldSystemFontOfSize:9];
    [_pageMain addSubview:ct];

    _cfgScroll = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 54, cw, 132)];
    _cfgScroll.backgroundColor = [UIColor colorWithRed:0.086 green:0.094 blue:0.122 alpha:1];
    _cfgScroll.layer.cornerRadius = 4;
    _cfgScroll.layer.borderWidth = 1;
    _cfgScroll.layer.borderColor = [UIColor colorWithRed:0.125 green:0.141 blue:0.176 alpha:1].CGColor;
    [_pageMain addSubview:_cfgScroll];

    CGFloat bw = (cw - 16) / 3.0;
    UIButton *bTest   = [self btn:@"测试发送" frame:CGRectMake(0, 196, bw, 30) target:@selector(onTest) size:11];
    UIButton *bReload = [self btn:@"重读"    frame:CGRectMake(bw + 8, 196, bw, 30) target:@selector(onReload) size:11];
    UIButton *bImport = [self btn:@"导入 txt" frame:CGRectMake((bw + 8) * 2, 196, bw, 30) target:@selector(onImport) size:11];
    [_pageMain addSubview:bTest];
    [_pageMain addSubview:bReload];
    [_pageMain addSubview:bImport];

    UIButton *bFake = [self btn:@"模拟击杀" frame:CGRectMake(0, 232, cw, 30) target:@selector(onFake) size:11];
    [_pageMain addSubview:bFake];

    _license = @"CHECKING";

    _keyField = [[UITextField alloc] initWithFrame:CGRectMake(0, 296, cw - 62, 28)];
    _keyField.placeholder = @"Valentino-...";
    _keyField.textColor = [UIColor whiteColor];
    _keyField.font = [UIFont systemFontOfSize:10];
    _keyField.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.07];
    _keyField.layer.cornerRadius = 4;
    _keyField.layer.borderWidth = 1;
    _keyField.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.14].CGColor;
    _keyField.autocorrectionType = UITextAutocorrectionTypeNo;
    _keyField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _keyField.delegate = self;
    [_pageMain addSubview:_keyField];

    _actBtn = [self btn:@"激活" frame:CGRectMake(cw - 56, 296, 56, 28) target:@selector(onActivate) size:11];
    [_pageMain addSubview:_actBtn];

    _licenseLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, 328, cw, 32)];
    _licenseLabel.numberOfLines = 2;
    _licenseLabel.textColor = [UIColor colorWithWhite:0.42 alpha:1];
    _licenseLabel.font = [UIFont systemFontOfSize:8];
    _licenseLabel.text = @"CHECKING";
    [_pageMain addSubview:_licenseLabel];

    // 未激活遮罩（盖住功能开关/配置/按钮，只留卡密输入与状态）
    _gate = [[UIView alloc] initWithFrame:CGRectMake(-4, -4, cw + 8, 292)];
    _gate.backgroundColor = [UIColor colorWithWhite:0.03 alpha:0.94];
    _gate.layer.cornerRadius = 8;
    [_pageMain addSubview:_gate];

    _gateLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, 110, cw, 60)];
    _gateLabel.numberOfLines = 3;
    _gateLabel.textAlignment = NSTextAlignmentCenter;
    _gateLabel.textColor = [UIColor colorWithWhite:0.75 alpha:1];
    _gateLabel.font = [UIFont systemFontOfSize:11];
    _gateLabel.text = @"";
    [_gate addSubview:_gateLabel];

    // 卡密输入移进遮罩，垂直居中，避免被裁掉
    _gate.frame = CGRectMake(-4, -4, cw + 8, bodyH - 4);
    [_gate addSubview:_keyField];
    _keyField.frame = CGRectMake(14, 118, cw - 150, 30);
    [_gate addSubview:_actBtn];
    _actBtn.frame = CGRectMake(cw - 70, 118, 58, 30);

    UIButton *pasteBtn = [self btn:@"粘贴" frame:CGRectMake(cw - 132, 118, 56, 30) target:@selector(onPaste) size:11];
    [_gate addSubview:pasteBtn];
    [_gate addSubview:_licenseLabel];
    _licenseLabel.frame = CGRectMake(14, 154, cw - 24, 40);
    _licenseLabel.numberOfLines = 2;
    _licenseLabel.textAlignment = NSTextAlignmentCenter;

    UILabel *hint = [[UILabel alloc] initWithFrame:CGRectMake(0, 268, cw, 40)];
    hint.numberOfLines = 2;
    hint.text = @"开关打开后，每击杀一次自动从当前配置循环发送一行。";
    hint.textColor = [UIColor colorWithWhite:0.4 alpha:1];
    hint.font = [UIFont systemFontOfSize:9];
    [_pageMain addSubview:hint];

    // --- CLOUD 页 ---
    _pageCloud = [[UIView alloc] initWithFrame:CGRectMake(0, 0, cw, bodyH - 12)];
    _pageCloud.hidden = YES;
    [_content addSubview:_pageCloud];

    UILabel *ut = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, cw, 14)];
    ut.text = @"RAW URL";
    ut.textColor = [UIColor colorWithWhite:0.42 alpha:1];
    ut.font = [UIFont boldSystemFontOfSize:9];
    [_pageCloud addSubview:ut];

    _urlField = [[UITextField alloc] initWithFrame:CGRectMake(0, 16, cw, 30)];
    _urlField.placeholder = @"https://cdn.jsdelivr.net/gh/user/repo@main/trashtalk.txt";
    _urlField.textColor = [UIColor whiteColor];
    _urlField.font = [UIFont systemFontOfSize:9];
    _urlField.backgroundColor = [UIColor colorWithRed:0.106 green:0.118 blue:0.153 alpha:1];
    _urlField.layer.cornerRadius = 4;
    _urlField.layer.borderWidth = 1;
    _urlField.layer.borderColor = [UIColor colorWithRed:0.125 green:0.141 blue:0.176 alpha:1].CGColor;
    _urlField.autocorrectionType = UITextAutocorrectionTypeNo;
    _urlField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _urlField.keyboardType = UIKeyboardTypeURL;
    _urlField.returnKeyType = UIReturnKeyDone;
    _urlField.delegate = self;
    [_pageCloud addSubview:_urlField];

    UIButton *bFetch = [self btn:@"拉取 / 预览" frame:CGRectMake(0, 52, cw, 30) target:@selector(onFetch) size:11];
    [_pageCloud addSubview:bFetch];

    _preview = [[UITextView alloc] initWithFrame:CGRectMake(0, 88, cw, 150)];
    _preview.backgroundColor = [UIColor colorWithRed:0.086 green:0.094 blue:0.122 alpha:1];
    _preview.textColor = [UIColor colorWithWhite:0.82 alpha:1];
    _preview.font = [UIFont monospacedSystemFontOfSize:9 weight:UIFontWeightRegular];
    _preview.editable = NO;
    _preview.layer.cornerRadius = 4;
    _preview.layer.borderWidth = 1;
    _preview.layer.borderColor = [UIColor colorWithRed:0.125 green:0.141 blue:0.176 alpha:1].CGColor;
    _preview.text = @"未拉取";
    [_pageCloud addSubview:_preview];

    UIButton *bUse = [self btn:@"使用此配置" frame:CGRectMake(0, 244, cw, 32) target:@selector(onUseCloud) size:11];
    [_pageCloud addSubview:bUse];

    // --- VISUALS 页（ESP）---
    _pageVisuals = [[UIView alloc] initWithFrame:CGRectMake(0, 0, cw, bodyH - 12)];
    _pageVisuals.hidden = YES;
    [_content addSubview:_pageVisuals];

    UILabel *vt = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, cw, 14)];
    vt.text = @"PLAYER ESP";
    vt.textColor = [UIColor colorWithWhite:0.42 alpha:1];
    vt.font = [UIFont boldSystemFontOfSize:9];
    [_pageVisuals addSubview:vt];

    _espSw = [[UISwitch alloc] initWithFrame:CGRectMake(0, 20, 51, 31)];
    _espSw.on = NO;
    _espSw.onTintColor = [UIColor colorWithRed:0.424 green:0.604 blue:0.839 alpha:1];
    [_espSw addTarget:self action:@selector(onEspToggle:) forControlEvents:UIControlEventValueChanged];
    [_pageVisuals addSubview:_espSw];

    UILabel *el = [[UILabel alloc] initWithFrame:CGRectMake(58, 26, 120, 18)];
    el.text = @"方框透视";
    el.textColor = [UIColor colorWithWhite:0.72 alpha:1];
    el.font = [UIFont systemFontOfSize:11];
    [_pageVisuals addSubview:el];

    _espInfo = [[UILabel alloc] initWithFrame:CGRectMake(0, 62, cw, 60)];
    _espInfo.numberOfLines = 3;
    _espInfo.textColor = [UIColor colorWithWhite:0.45 alpha:1];
    _espInfo.font = [UIFont systemFontOfSize:9];
    _espInfo.text = @"读取 PlayerController 坐标 → Camera.WorldToScreenPoint 投影 → 方框绘制。关闭开关立即停止。";
    [_pageVisuals addSubview:_espInfo];

    // --- MISC 页（第三人称 / Anti-Aim，可滚动）---
    _pageMisc = [[UIView alloc] initWithFrame:CGRectMake(0, 0, cw, bodyH - 12)];
    _pageMisc.hidden = YES;
    [_content addSubview:_pageMisc];

    _miscScroll = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 0, cw, bodyH - 12)];
    _miscScroll.showsVerticalScrollIndicator = YES;
    _miscScroll.alwaysBounceVertical = YES;
    _miscScroll.backgroundColor = [UIColor clearColor];
    [_pageMisc addSubview:_miscScroll];

    _aaSw = [[UISwitch alloc] initWithFrame:CGRectMake(0, 2, 51, 31)];
    _aaSw.on = NO;
    _aaSw.onTintColor = [UIColor colorWithRed:0.424 green:0.604 blue:0.839 alpha:1];
    [_aaSw addTarget:self action:@selector(onAaToggle:) forControlEvents:UIControlEventValueChanged];
    [_miscScroll addSubview:_aaSw];
    UILabel *tl2 = [[UILabel alloc] initWithFrame:CGRectMake(56, 8, 140, 18)];
    tl2.text = @"Anti-Aim";
    tl2.textColor = [UIColor colorWithWhite:0.72 alpha:1];
    tl2.font = [UIFont systemFontOfSize:10];
    [_miscScroll addSubview:tl2];

    // ---- PITCH 区 ----
    _pitchBox = [[UIView alloc] initWithFrame:CGRectMake(0, 44, cw, 104)];
    _pitchBox.hidden = YES;
    [_miscScroll addSubview:_pitchBox];

    UILabel *pt = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 60, 14)];
    pt.text = @"PITCH";
    pt.textColor = [UIColor colorWithWhite:0.42 alpha:1];
    pt.font = [UIFont boldSystemFontOfSize:9];
    [_pitchBox addSubview:pt];

    NSArray *pnames = @[@"UP", @"ZERO", @"DOWN", @"RAND", @"CUST"];
    CGFloat pw5 = (cw - 16) / 5.0;
    _pitchBtns = [NSMutableArray array];
    for (int i = 0; i < 5; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        b.frame = CGRectMake(i * (pw5 + 4), 16, pw5, 26);
        b.tag = i;
        [b setTitle:pnames[i] forState:UIControlStateNormal];
        [b setTitleColor:[UIColor colorWithWhite:0.85 alpha:1] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:9];
        b.backgroundColor = [UIColor colorWithRed:0.106 green:0.118 blue:0.153 alpha:1];
        b.layer.cornerRadius = 4;
        b.layer.borderWidth = 1;
        b.layer.borderColor = [UIColor colorWithRed:0.145 green:0.161 blue:0.204 alpha:1].CGColor;
        [b addTarget:self action:@selector(onPitchMode:) forControlEvents:UIControlEventTouchUpInside];
        [_pitchBox addSubview:b];
        [_pitchBtns addObject:b];
    }

    _slPitch = [[UISlider alloc] initWithFrame:CGRectMake(0, 48, cw - 84, 24)];
    _slPitch.minimumValue = 0; _slPitch.maximumValue = 1;
    _slPitch.value = (g_pitch_custom + 89.0f) / 178.0f;
    _slPitch.tag = 0;
    [_slPitch addTarget:self action:@selector(onSlider:) forControlEvents:UIControlEventValueChanged];
    [_pitchBox addSubview:_slPitch];

    _lbMisc = [[UILabel alloc] initWithFrame:CGRectMake(cw - 80, 52, 80, 16)];
    _lbMisc.textColor = [UIColor colorWithWhite:0.6 alpha:1];
    _lbMisc.font = [UIFont systemFontOfSize:9];
    [_pitchBox addSubview:_lbMisc];

    _slRand = [[UISlider alloc] initWithFrame:CGRectMake(0, 74, cw - 84, 24)];
    _slRand.minimumValue = 0; _slRand.maximumValue = 1;
    _slRand.value = g_rand_speed / 720.0f;
    _slRand.tag = 1;
    [_slRand addTarget:self action:@selector(onSlider:) forControlEvents:UIControlEventValueChanged];
    [_pitchBox addSubview:_slRand];

    // ---- YAW 区 ----
    _yawBox = [[UIView alloc] initWithFrame:CGRectMake(0, 152, cw, 140)];
    _yawBox.hidden = YES;
    [_miscScroll addSubview:_yawBox];

    UILabel *yt = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 60, 14)];
    yt.text = @"YAW";
    yt.textColor = [UIColor colorWithWhite:0.42 alpha:1];
    yt.font = [UIFont boldSystemFontOfSize:9];
    [_yawBox addSubview:yt];

    NSArray *ynames = @[@"STATIC", @"BACK", @"JITTER", @"SPIN"];
    CGFloat yw4 = (cw - 12) / 4.0;
    _yawBtns = [NSMutableArray array];
    for (int i = 0; i < 4; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        b.frame = CGRectMake(i * (yw4 + 4), 16, yw4, 26);
        b.tag = i;
        [b setTitle:ynames[i] forState:UIControlStateNormal];
        [b setTitleColor:[UIColor colorWithWhite:0.85 alpha:1] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:9];
        b.backgroundColor = [UIColor colorWithRed:0.106 green:0.118 blue:0.153 alpha:1];
        b.layer.cornerRadius = 4;
        b.layer.borderWidth = 1;
        b.layer.borderColor = [UIColor colorWithRed:0.145 green:0.161 blue:0.204 alpha:1].CGColor;
        [b addTarget:self action:@selector(onYawMode:) forControlEvents:UIControlEventTouchUpInside];
        [_yawBox addSubview:b];
        [_yawBtns addObject:b];
    }

    _slJitBase = [[UISlider alloc] initWithFrame:CGRectMake(0, 48, cw - 84, 24)];
    _slJitBase.minimumValue = 0; _slJitBase.maximumValue = 1;
    _slJitBase.value = (g_jit_base + 180.0f) / 360.0f;
    _slJitBase.tag = 2;
    [_slJitBase addTarget:self action:@selector(onSlider:) forControlEvents:UIControlEventValueChanged];
    [_yawBox addSubview:_slJitBase];

    _slJitSpeed = [[UISlider alloc] initWithFrame:CGRectMake(0, 74, cw - 84, 24)];
    _slJitSpeed.minimumValue = 0; _slJitSpeed.maximumValue = 1;
    _slJitSpeed.value = g_jit_speed / 720.0f;
    _slJitSpeed.tag = 3;
    [_slJitSpeed addTarget:self action:@selector(onSlider:) forControlEvents:UIControlEventValueChanged];
    [_yawBox addSubview:_slJitSpeed];

    _slSpin = [[UISlider alloc] initWithFrame:CGRectMake(0, 100, cw - 84, 24)];
    _slSpin.minimumValue = 0; _slSpin.maximumValue = 1;
    _slSpin.value = g_spin_speed / 1080.0f;
    _slSpin.tag = 4;
    [_slSpin addTarget:self action:@selector(onSlider:) forControlEvents:UIControlEventValueChanged];
    [_yawBox addSubview:_slSpin];

    UILabel *hint2 = [[UILabel alloc] initWithFrame:CGRectMake(0, 400, cw, 56)];
    hint2.numberOfLines = 4;
    hint2.textColor = [UIColor colorWithWhite:0.4 alpha:1];
    hint2.font = [UIFont systemFontOfSize:9];
    hint2.text = @"PITCH 只动头骨，YAW 只动模型根。\n上下滑动查看更多，开关关闭时对应分区自动隐藏。";
    [_miscScroll addSubview:hint2];

    _miscScroll.contentSize = CGSizeMake(cw, 470);

    // --- Ragebot 页 ---
    _pageRage = [[UIView alloc] initWithFrame:CGRectMake(0, 0, cw, bodyH - 12)];
    _pageRage.hidden = YES;
    [_content addSubview:_pageRage];

    UILabel *rt = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, cw, 14)];
    rt.text = @"RAGEBOT";
    rt.textColor = [UIColor colorWithWhite:0.42 alpha:1];
    rt.font = [UIFont boldSystemFontOfSize:9];
    [_pageRage addSubview:rt];

    _nsSw = [[UISwitch alloc] initWithFrame:CGRectMake(0, 22, 51, 31)];
    _nsSw.on = NO;
    _nsSw.onTintColor = [UIColor colorWithRed:0.424 green:0.604 blue:0.839 alpha:1];
    [_nsSw addTarget:self action:@selector(onNsToggle:) forControlEvents:UIControlEventValueChanged];
    [_pageRage addSubview:_nsSw];
    UILabel *nsl = [[UILabel alloc] initWithFrame:CGRectMake(56, 28, 160, 18)];
    nsl.text = @"无扩散 (No Spread)";
    nsl.textColor = [UIColor colorWithWhite:0.72 alpha:1];
    nsl.font = [UIFont systemFontOfSize:10];
    [_pageRage addSubview:nsl];

    _dtSw = [[UISwitch alloc] initWithFrame:CGRectMake(0, 62, 51, 31)];
    _dtSw.on = NO;
    _dtSw.onTintColor = [UIColor colorWithRed:0.424 green:0.604 blue:0.839 alpha:1];
    [_dtSw addTarget:self action:@selector(onDtToggle:) forControlEvents:UIControlEventValueChanged];
    [_pageRage addSubview:_dtSw];
    UILabel *dtl = [[UILabel alloc] initWithFrame:CGRectMake(56, 68, 160, 18)];
    dtl.text = @"Double Tap (2s 充能)";
    dtl.textColor = [UIColor colorWithWhite:0.72 alpha:1];
    dtl.font = [UIFont systemFontOfSize:10];
    [_pageRage addSubview:dtl];

    _rfSw = [[UISwitch alloc] initWithFrame:CGRectMake(0, 102, 51, 31)];
    _rfSw.on = NO;
    _rfSw.onTintColor = [UIColor colorWithRed:0.424 green:0.604 blue:0.839 alpha:1];
    [_rfSw addTarget:self action:@selector(onRfToggle:) forControlEvents:UIControlEventValueChanged];
    [_pageRage addSubview:_rfSw];
    UILabel *rfl = [[UILabel alloc] initWithFrame:CGRectMake(56, 108, 160, 18)];
    rfl.text = @"速射 (Rapid Fire 10发/秒)";
    rfl.textColor = [UIColor colorWithWhite:0.72 alpha:1];
    rfl.font = [UIFont systemFontOfSize:10];
    [_pageRage addSubview:rfl];

    _aimSw = [[UISwitch alloc] initWithFrame:CGRectMake(0, 142, 51, 31)];
    _aimSw.on = NO;
    _aimSw.onTintColor = [UIColor colorWithRed:0.424 green:0.604 blue:0.839 alpha:1];
    [_aimSw addTarget:self action:@selector(onAimToggle:) forControlEvents:UIControlEventValueChanged];
    [_pageRage addSubview:_aimSw];
    UILabel *aiml = [[UILabel alloc] initWithFrame:CGRectMake(56, 148, 160, 18)];
    aiml.text = @"Aimbot（转向最近目标）";
    aiml.textColor = [UIColor colorWithWhite:0.72 alpha:1];
    aiml.font = [UIFont systemFontOfSize:10];
    [_pageRage addSubview:aiml];



    // --- Helper 页（投掷物助手）---
    _pageHelper = [[UIView alloc] initWithFrame:CGRectMake(0, 0, cw, bodyH - 12)];
    _pageHelper.hidden = YES;
    [_content addSubview:_pageHelper];

    UILabel *ht = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, cw, 14)];
    ht.text = @"GRENADE HELPER";
    ht.textColor = [UIColor colorWithWhite:0.42 alpha:1];
    ht.font = [UIFont boldSystemFontOfSize:9];
    [_pageHelper addSubview:ht];

    _ghSw = [[UISwitch alloc] initWithFrame:CGRectMake(0, 22, 51, 31)];
    _ghSw.on = NO;
    _ghSw.onTintColor = [UIColor colorWithRed:0.424 green:0.604 blue:0.839 alpha:1];
    [_ghSw addTarget:self action:@selector(onGhToggle:) forControlEvents:UIControlEventValueChanged];
    [_pageHelper addSubview:_ghSw];
    _ghAutoSw = [[UISwitch alloc] initWithFrame:CGRectMake(0, 62, 51, 31)];
    _ghAutoSw.on = NO;
    _ghAutoSw.onTintColor = [UIColor colorWithRed:0.424 green:0.604 blue:0.839 alpha:1];
    [_ghAutoSw addTarget:self action:@selector(onGhAutoToggle:) forControlEvents:UIControlEventValueChanged];
    [_pageHelper addSubview:_ghAutoSw];
    UILabel *ghal = [[UILabel alloc] initWithFrame:CGRectMake(56, 68, 170, 18)];
    ghal.text = @"自动对准投掷角";
    ghal.textColor = [UIColor colorWithWhite:0.72 alpha:1];
    ghal.font = [UIFont systemFontOfSize:10];
    [_pageHelper addSubview:ghal];

    UILabel *ghl = [[UILabel alloc] initWithFrame:CGRectMake(56, 28, 170, 18)];
    ghl.text = @"投掷物助手";
    ghl.textColor = [UIColor colorWithWhite:0.72 alpha:1];
    ghl.font = [UIFont systemFontOfSize:10];
    [_pageHelper addSubview:ghl];

    UILabel *hh = [[UILabel alloc] initWithFrame:CGRectMake(0, 150, cw, 70)];
    hh.numberOfLines = 4;
    hh.textColor = [UIColor colorWithWhite:0.45 alpha:1];
    hh.font = [UIFont systemFontOfSize:9];
    hh.text = @"内置 310 个点位，按当前地图与手上投掷物自动筛选。\n偏差<3 单位时自动把视角对准投掷角。\n自动跳投需要输入注入，暂未实现。";
    [_pageHelper addSubview:hh];

    // --- 装饰占位页 ---
    _pageEmpty = [[UIView alloc] initWithFrame:CGRectMake(0, 0, cw, bodyH - 12)];
    _pageEmpty.hidden = YES;
    [_content addSubview:_pageEmpty];

    UIView *dash = [[UIView alloc] initWithFrame:CGRectMake(0, 0, cw, bodyH - 60)];
    dash.backgroundColor = [UIColor colorWithRed:0.075 green:0.082 blue:0.110 alpha:1];
    dash.layer.cornerRadius = 6;
    dash.layer.borderWidth = 1;
    dash.layer.borderColor = [UIColor colorWithRed:0.125 green:0.141 blue:0.176 alpha:1].CGColor;
    [_pageEmpty addSubview:dash];

    UILabel *soon = [[UILabel alloc] initWithFrame:CGRectMake(0, dash.frame.size.height / 2 - 10, cw, 20)];
    soon.text = @"COMING SOON";
    soon.textColor = [UIColor colorWithWhite:0.3 alpha:1];
    soon.font = [UIFont boldSystemFontOfSize:12];
    soon.textAlignment = NSTextAlignmentCenter;
    [dash addSubview:soon];

    [self rebuildConfigList];
    [self refreshMisc];
    [self startGyro];
    [self unlockUI:YES];
    NSString *savedKey = nil;
    if (savedKey.length) { _keyField.text = savedKey; [self verifyKey:savedKey]; }
    else { _licenseLabel.text = @"UNLOCKED"; }
}

- (void)onEspToggle:(UISwitch *)s
{
    g_esp_on = s.on ? 1 : 0;
    tt_log(@"esp=%d", g_esp_on);
    if (!_espTimer) {
        _espTimer = [NSTimer timerWithTimeInterval:0.1 repeats:YES block:^(NSTimer *t){ [self espRefresh]; }];
        [[NSRunLoop mainRunLoop] addTimer:_espTimer forMode:NSRunLoopCommonModes];
    }
    if (!g_esp_on) {
        for (UIView *v in _espViews) v.hidden = YES;
        _espInfo.text = @"ESP 已关闭";
    }
}

- (void)espRefresh
{
    if (!g_esp_on) return;
    g_esp_scale = (float)[UIScreen mainScreen].scale;
    if (g_esp_scale < 0.5f) g_esp_scale = 1.0f;
    int n = esp_compute((float)(self.bounds.size.width * g_esp_scale),
                        (float)(self.bounds.size.height * g_esp_scale));
    static int lastN = -1;
    if (n != lastN) {
        tt_log(@"esp boxes=%d", n);
        lastN = n;
    }
    NSUInteger cap = _espViews.count;
    for (NSUInteger i = 0; i < cap; i++) {
        UIView *v = _espViews[i];
        if ((int)i < n) {
            esp_box_t *b = &g_boxes[i];
            v.hidden = NO;
            v.frame = CGRectMake(b->x, b->y, b->w, b->h);
        } else {
            v.hidden = YES;
        }
    }
    if (n > 0) {
        _espInfo.text = [NSString stringWithFormat:@"检测到 %d 个目标", n];
    } else if (g_esp_on) {
        _espInfo.text = @"暂无目标（未进对局或相机未就绪）";
    }
}

- (void)onLink:(CADisplayLink *)l
{
    [self combatTick];
}

- (void)startCombatTimer
{
    if (_combatTimer || _link) return;
    if ([CADisplayLink class]) {
        _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(onLink:)];
        [_link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
        tt_log(@"combat tick via CADisplayLink (vsync)");
        return;
    }
    _combatTimer = [NSTimer timerWithTimeInterval:0.03 repeats:YES block:^(NSTimer *t){ [self combatTick]; }];
    [[NSRunLoop mainRunLoop] addTimer:_combatTimer forMode:NSRunLoopCommonModes];
}

- (void)combatTick
{
    if (g_aa_on) aa_apply();
    if (g_aim_on) { aim_scan(); aim_apply(); }
    if (g_gh_on) { gh_update(); if (_ghLabel) _ghLabel.text = [NSString stringWithUTF8String:g_gh_text]; }
    [self updateIndicators];
}

- (void)onTpToggle:(UISwitch *)s
{
    if (!s.on) tp_restore();
    g_tp_on = s.on ? 1 : 0;
    tt_log(@"tp=%d", g_tp_on);
    [self startCombatTimer];
    [self refreshMisc];
}

- (void)onAaToggle:(UISwitch *)s
{
    if (!s.on) aa_restore();
    g_aa_on = s.on ? 1 : 0;
    tt_log(@"aa=%d pitch_mode=%d yaw_mode=%d", g_aa_on, g_pitch_mode, g_yaw_mode);
    [self startCombatTimer];
    [self refreshMisc];
}

- (void)onPitchMode:(UIButton *)b
{
    g_pitch_mode = (int)b.tag;
    g_rand_cur = -89.0f;
    tt_log(@"pitch_mode=%d", g_pitch_mode);
    [self refreshMisc];
}

- (void)onYawMode:(UIButton *)b
{
    g_yaw_mode = (int)b.tag;
    g_jit_phase = 0.0f;
    g_spin_phase = 0.0f;
    tt_log(@"yaw_mode=%d", g_yaw_mode);
    [self refreshMisc];
}

- (void)onSlider:(UISlider *)sl
{
    CGFloat x = sl.value;
    switch (sl.tag) {
        case 0: g_pitch_custom = -89.0f + 178.0f * (float)x; break;
        case 1: g_rand_speed   = 720.0f * (float)x; break;
        case 2: g_jit_base     = -180.0f + 360.0f * (float)x; break;
        case 3: g_jit_speed    = 720.0f * (float)x; break;
        case 4: g_spin_speed   = 1080.0f * (float)x; break;
    }
    [self refreshMisc];
}

- (void)refreshMisc
{
    UIColor *acc  = [UIColor colorWithRed:0.424 green:0.604 blue:0.839 alpha:1];
    UIColor *accBg= [UIColor colorWithRed:0.424 green:0.604 blue:0.839 alpha:0.22];
    UIColor *bg   = [UIColor colorWithRed:0.106 green:0.118 blue:0.153 alpha:1];
    UIColor *txt  = [UIColor colorWithWhite:0.85 alpha:1];

    for (UIButton *b in _pitchBtns) {
        int on = ((int)b.tag == g_pitch_mode);
        b.backgroundColor = on ? accBg : bg;
        [b setTitleColor:(on ? acc : txt) forState:UIControlStateNormal];
    }
    for (UIButton *b in _yawBtns) {
        int on = ((int)b.tag == g_yaw_mode);
        b.backgroundColor = on ? accBg : bg;
        [b setTitleColor:(on ? acc : txt) forState:UIControlStateNormal];
    }

    _slPitch.enabled   = (g_pitch_mode == 4);
    _slRand.enabled    = (g_pitch_mode == 3);
    _slJitBase.enabled = (g_yaw_mode == 2);
    _slJitSpeed.enabled= (g_yaw_mode == 2);
    _slSpin.enabled    = (g_yaw_mode == 3);

    // 分区随开关显隐
    _pitchBox.hidden = !_aaSw.on;
    _yawBox.hidden   = !_aaSw.on;

    _lbMisc.text = [NSString stringWithFormat:@"%.0f°", g_pitch_custom];
}

- (void)addRaindrops
{
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.opaque = NO;
    UIGraphicsImageRenderer *ren = [[UIGraphicsImageRenderer alloc] initWithSize:_panel.bounds.size format:fmt];
    UIImage *img = [ren imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGContextRef c = ctx.CGContext;
        for (int i = 0; i < 90; i++) {
            CGFloat x = (CGFloat)(arc4random_uniform(10000)) / 10000.0f * self->_panel.bounds.size.width;
            CGFloat y = (CGFloat)(arc4random_uniform(10000)) / 10000.0f * self->_panel.bounds.size.height;
            CGFloat r = 1.5f + (CGFloat)(arc4random_uniform(40)) / 10.0f;
            CGContextSetFillColorWithColor(c, [UIColor colorWithWhite:1.0 alpha:0.05 + 0.06 * r / 5.5f].CGColor);
            CGContextFillEllipseInRect(c, CGRectMake(x - r, y - r, r * 2, r * 2));
            CGContextSetFillColorWithColor(c, [UIColor colorWithWhite:1.0 alpha:0.10].CGColor);
            CGContextFillEllipseInRect(c, CGRectMake(x - r * 0.35f, y - r * 0.55f, r * 0.5f, r * 0.5f));
        }
    }];
    UIImageView *drops = [[UIImageView alloc] initWithImage:img];
    drops.frame = _panel.bounds;
    drops.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    drops.userInteractionEnabled = NO;
    drops.alpha = 0.55;
    [_panel insertSubview:drops atIndex:1];
}

- (void)loadBubbleImage
{
    // 悬浮球图标（网络图，失败就保留 CA 文本）
    NSURL *u = [NSURL URLWithString:@"https://raw.githubusercontent.com/yligkj9751-ai/-9n7-G-RWg-Shru-U--1E-LR-/refs/heads/main/46FC0546-4267-4EBC-840E-F5A05DC238D9.png"];
    if (!u) return;
    NSURLSessionDataTask *t =
    [[NSURLSession sharedSession] dataTaskWithURL:u
                                 completionHandler:^(NSData *data, NSURLResponse *r, NSError *e) {
        if (!data.length) { tt_log(@"bubble image fail"); return; }
        UIImage *img = [UIImage imageWithData:data];
        if (!img) { tt_log(@"bubble image decode fail"); return; }
        dispatch_async(dispatch_get_main_queue(), ^{
            [self->_bubble setBackgroundImage:img forState:UIControlStateNormal];
            [self->_bubble setTitle:@"" forState:UIControlStateNormal];
            self->_bubble.layer.cornerRadius = self->_bubble.bounds.size.width * 0.5;
            tt_log(@"bubble image ok");
        });
    }];
    [t resume];
}

- (void)applyGyro:(double)roll pitch:(double)pitch
{
    if (!_bubble) return;
    // 首次采基准：手机当前姿态 = 正对，不再随绝对角度倾斜
    if (!_gBase) { _gRoll0 = roll; _gPitch0 = pitch; _gBase = YES; }

    double dr = roll - _gRoll0;
    double dp = pitch - _gPitch0;
    if (dr >  0.45) dr =  0.45; if (dr < -0.45) dr = -0.45;
    if (dp >  0.45) dp =  0.45; if (dp < -0.45) dp = -0.45;

    CATransform3D t = CATransform3DIdentity;
    t.m34 = -1.0 / 900.0;
    t = CATransform3DRotate(t, (CGFloat)(dp * 0.45), 1, 0, 0);
    t = CATransform3DRotate(t, (CGFloat)(dr * 0.45), 0, 1, 0);
    _bubble.layer.transform = t;
    if (_panel) _panel.layer.transform = t;
}

- (void)startGyro
{
    void *h = dlopen("/System/Library/Frameworks/CoreMotion.framework/CoreMotion", RTLD_LAZY);
    id mm = nil;
    Class C = NSClassFromString(@"CMMotionManager");
    if (!C) { tt_log(@"gyro: 无 CMMotionManager"); return; }
    mm = [[C alloc] init];
    if (!mm) return;
    SEL sStart = NSSelectorFromString(@"startDeviceMotionUpdates");
    if (![mm respondsToSelector:sStart]) { tt_log(@"gyro: 无 startDeviceMotionUpdates"); return; }
    [mm performSelector:sStart];

    // 每秒 30 次取姿态
    __weak typeof(self) weakSelf = self;
    NSTimer *tm = [NSTimer timerWithTimeInterval:1.0/30.0 repeats:YES block:^(NSTimer *t){
        id m2 = mm;
        if (!m2) return;
        SEL sDev = NSSelectorFromString(@"deviceMotion");
        if (![m2 respondsToSelector:sDev]) return;
        id dev = [m2 performSelector:sDev];
        if (!dev) return;
        SEL sAtt = NSSelectorFromString(@"attitude");
        if (![dev respondsToSelector:sAtt]) return;
        id att = [dev performSelector:sAtt];
        if (!att) return;
        double roll = 0, pitch = 0;
        SEL sRoll = NSSelectorFromString(@"roll");
        SEL sPitch = NSSelectorFromString(@"pitch");
        if ([att respondsToSelector:sRoll]) {
            NSInvocation *inv = [NSInvocation invocationWithMethodSignature:[att methodSignatureForSelector:sRoll]];
            [inv setTarget:att]; [inv setSelector:sRoll]; [inv invoke];
            [inv getReturnValue:&roll];
        }
        if ([att respondsToSelector:sPitch]) {
            NSInvocation *inv = [NSInvocation invocationWithMethodSignature:[att methodSignatureForSelector:sPitch]];
            [inv setTarget:att]; [inv setSelector:sPitch]; [inv invoke];
            [inv getReturnValue:&pitch];
        }
        [weakSelf applyGyro:roll pitch:pitch];
    }];
    [[NSRunLoop mainRunLoop] addTimer:tm forMode:NSRunLoopCommonModes];
    tt_log(@"gyro started");
}

- (void)startIntro
{
    if (_intro) return;
    CGFloat W = self.bounds.size.width;
    CGFloat cw2 = 258, ch2 = 62;
    _intro = [[UIView alloc] initWithFrame:CGRectMake(W + cw2, 54, cw2, ch2)];
    _intro.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.72];
    _intro.layer.cornerRadius = 10;
    _intro.layer.borderWidth = 1;
    _intro.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
    _intro.clipsToBounds = YES;
    [self addSubview:_intro];

    UIBlurEffect *blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialLight];
    UIVisualEffectView *gv = [[UIVisualEffectView alloc] initWithEffect:blur];
    gv.frame = _intro.bounds;
    gv.userInteractionEnabled = NO;
    [_intro insertSubview:gv atIndex:0];

    // 左侧 CA
    UILabel *ca = [[UILabel alloc] initWithFrame:CGRectMake(10, 12, 46, 38)];
    ca.text = @"VA";
    ca.textColor = [UIColor whiteColor];
    ca.font = [UIFont boldSystemFontOfSize:26];
    [_intro addSubview:ca];

    // 右上 Ciallo
    UILabel *nm = [[UILabel alloc] initWithFrame:CGRectMake(62, 9, 140, 16)];
    nm.text = @"Valentino";
    nm.textColor = [UIColor whiteColor];
    nm.font = [UIFont boldSystemFontOfSize:12];
    [_intro addSubview:nm];

    // CA 后面下方：进度文案（白色 70%）
    _introState = [[UILabel alloc] initWithFrame:CGRectMake(62, 27, 150, 14)];
    _introState.text = @"Initialization in progress";
    _introState.textColor = [UIColor colorWithWhite:1.0 alpha:0.7];
    _introState.font = [UIFont systemFontOfSize:9];
    _introState.adjustsFontSizeToFitWidth = YES;
    _introState.minimumScaleFactor = 0.6;
    [_intro addSubview:_introState];

    // 右上角计数
    _introCount = [[UILabel alloc] initWithFrame:CGRectMake(cw2 - 68, 9, 58, 14)];
    _introCount.text = @"1 of 10";
    _introCount.textAlignment = NSTextAlignmentRight;
    _introCount.textColor = [UIColor colorWithWhite:1.0 alpha:0.7];
    _introCount.font = [UIFont systemFontOfSize:9];
    [_intro addSubview:_introCount];

    // 弹出动画
    [UIView animateWithDuration:0.45 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        CGRect f = self->_intro.frame;
        f.origin.x = W - cw2 - 12;
        self->_intro.frame = f;
    } completion:nil];

    // 3 秒 -> 6 of 10
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        self->_introCount.text = @"6 of 10";
        self->_introState.text = @"Loading modules";
    });
    // 30 秒 -> 10 of 10，随后硬卡 1 秒
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(33 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        self->_introCount.text = @"10 of 10";
        self->_introState.text = @"Ready";
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [NSThread sleepForTimeInterval:1.0];   // 真卡一秒
            [UIView animateWithDuration:0.35 animations:^{
                self->_intro.alpha = 0.0;
            } completion:^(BOOL ok) {
                [self->_intro removeFromSuperview];
                self->_intro = nil;
                self->_bubble.hidden = NO;          // 注入动画结束后才出现球
            }];
        });
    });
}

- (NSString *)hwid
{
    static NSString *cached = nil;
    if (cached) return cached;
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    NSString *old = [d stringForKey:@"ciallo_hwid"];
    if (old.length) { cached = old; return cached; }

    NSString *idfv = [[[UIDevice currentDevice] identifierForVendor] UUIDString] ?: @"";
    NSString *model = [UIDevice currentDevice].model ?: @"";
    NSString *sysv = [UIDevice currentDevice].systemVersion ?: @"";
    NSString *raw = [NSString stringWithFormat:@"%@|%@|%@|cf", idfv, model, sysv];

    // FNV-1a 32bit x2 -> 16 hex
    uint32_t h1 = 2166136261u, h2 = 2166136279u;
    const char *p2 = [raw UTF8String];
    for (int i = 0; p2 && p2[i]; i++) {
        h1 = (h1 ^ (uint32_t)p2[i]) * 16777619u;
        h2 = (h2 + (uint32_t)p2[i]) * 2246822519u;
    }
    NSString *hex = [NSString stringWithFormat:@"%08X%08X", h1, h2];
    NSString *hw = [hex substringToIndex:16];
    [d setObject:hw forKey:@"ciallo_hwid"];
    cached = hw;
    tt_log(@"hwid=%@", hw);
    return cached;
}

- (void)checkLicense
{
    NSString *hw = [self hwid];
    NSString *blob = @"https://github.com/yligkj9751-ai/-9n7-G-RWg-Shru-U--1E-LR-/blob/main/Ko86u%3CBjQ5%251vLM8ObJhmoOqH5GmD!V%5EOAb20W";
    NSString *raw = [blob stringByReplacingOccurrencesOfString:@"https://github.com/" withString:@"https://raw.githubusercontent.com/"];
    raw = [raw stringByReplacingOccurrencesOfString:@"/blob/main/" withString:@"/refs/heads/main/"];
    NSURL *u = [NSURL URLWithString:raw];

    // 上报 HWID（服务端可自行接收；失败只记日志）
    NSString *up = @"https://github.com/yligkj9751-ai/-9n7-G-RWg-Shru-U--1E-LR-/blob/main/Hv0DtRd9%2B%25e0H3AL%5EMGZ%3E%266Cli2oxKD6%5EqPn0m";
    NSString *upRaw = [up stringByReplacingOccurrencesOfString:@"https://github.com/" withString:@"https://raw.githubusercontent.com/"];
    upRaw = [upRaw stringByReplacingOccurrencesOfString:@"/blob/main/" withString:@"/refs/heads/main/"];
    NSURL *upURL = [NSURL URLWithString:[upRaw stringByAppendingFormat:@"?hwid=%@", hw]];
    if (upURL) {
        NSURLSessionDataTask *t2 = [[NSURLSession sharedSession] dataTaskWithURL:upURL
                                                             completionHandler:^(NSData *d2, NSURLResponse *r2, NSError *e2){
            tt_log(@"hwid upload rc=%ld", (long)[(NSHTTPURLResponse *)r2 statusCode]);
        }];
        [t2 resume];
    }

    if (!u) { _license = @"UNKNOWN"; return; }
    NSURLSessionDataTask *t =
    [[NSURLSession sharedSession] dataTaskWithURL:u
                                 completionHandler:^(NSData *data, NSURLResponse *r, NSError *e) {
        NSString *body = data.length ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
        BOOL ok = [body containsString:hw];
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_license = ok ? @"LICENSED" : @"UNLICENSED";
            if (self->_licenseLabel) {
                self->_licenseLabel.text = [NSString stringWithFormat:@"%@ · %@", self->_license, hw];
            }
            tt_log(@"license=%@ hwid=%@ reachable=%d", self->_license, hw, body != nil);
        });
    }];
    [t resume];
}

- (void)onPaste
{
    NSString *t = UIPasteboard.generalPasteboard.string;
    if (!t.length) { _licenseLabel.text = @"剪贴板为空"; return; }
    t = [t stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    _keyField.text = t;
    _licenseLabel.text = [NSString stringWithFormat:@"已粘贴 %lu 字符", (unsigned long)t.length];
    tt_log(@"pasted key len=%lu", (unsigned long)t.length);
}

- (void)onActivate
{
    NSString *k = [_keyField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!k.length) { _licenseLabel.text = @"请输入卡密"; return; }
    [self verifyKey:k];
    [self pushHWID:k];
}

- (void)verifyKey:(NSString *)key
{
    NSString *raw = @"https://raw.githubusercontent.com/yligkj9751-ai/-9n7-G-RWg-Shru-U--1E-LR-/refs/heads/main/Ko86u%3CBjQ5%251vLM8ObJhmoOqH5GmD%21V%5EOAb20W";
    NSURL *u = [NSURL URLWithString:raw];
    if (!u) { _licenseLabel.text = @"URL 无效"; return; }
    _licenseLabel.text = @"验证中…";
    NSURLSessionDataTask *t = [[NSURLSession sharedSession] dataTaskWithURL:u
        completionHandler:^(NSData *data, NSURLResponse *r, NSError *e) {
        NSString *body = data.length ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
        BOOL ok = NO;
        if (body.length) {
            for (NSString *ln in [body componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
                if ([[ln stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] isEqualToString:key]) { ok = YES; break; }
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_license = ok ? @"LICENSED" : @"INVALID";
            if (ok) [[NSUserDefaults standardUserDefaults] setObject:key forKey:@"ciallo_key"];
            [self unlockUI:ok];
            self->_licenseLabel.text = [NSString stringWithFormat:@"%@ · %@", self->_license, [self hwid]];
            tt_log(@"license=%@ keylen=%lu", self->_license, (unsigned long)key.length);
        });
    }];
    [t resume];
}

- (NSString *)tokenFromDisk
{
    NSString *doc = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
    NSString *p = [doc stringByAppendingPathComponent:@"ciallo_token.txt"];
    NSString *t = [NSString stringWithContentsOfFile:p encoding:NSUTF8StringEncoding error:NULL];
    if (!t.length) return nil;
    return [t stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

- (void)pushHWID:(NSString *)key
{
    NSString *tok = [self tokenFromDisk];
    if (!tok.length) { tt_log(@"无 token 文件，跳过 HWID 上报"); return; }

    NSString *api = @"https://api.github.com/repos/yligkj9751-ai/-9n7-G-RWg-Shru-U--1E-LR-/contents/Hv0DtRd9%2B%25e0H3AL%5EMGZ%3E%266Cli2oxKD6%5EqPn0m";
    NSMutableURLRequest *get = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:api]];
    [get setValue:[NSString stringWithFormat:@"token %@", tok] forHTTPHeaderField:@"Authorization"];
    [get setValue:@"application/vnd.github+json" forHTTPHeaderField:@"Accept"];

    NSURLSessionDataTask *t = [[NSURLSession sharedSession] dataTaskWithRequest:get
        completionHandler:^(NSData *data, NSURLResponse *r, NSError *e) {
        NSDictionary *j = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
        NSString *sha = j[@"sha"];
        NSString *old = @"";
        if (j[@"content"]) {
            NSData *cd = [[NSData alloc] initWithBase64EncodedString:j[@"content"] options:NSDataBase64DecodingIgnoreUnknownCharacters];
            if (cd.length) old = [[NSString alloc] initWithData:cd encoding:NSUTF8StringEncoding] ?: @"";
        }
        NSString *hw = [self hwid];
        if ([old containsString:hw]) { tt_log(@"HWID 已存在，跳过"); return; }
        NSString *now = [NSString stringWithFormat:@"%@\n%@\n", old, hw];
        NSData *enc = [now dataUsingEncoding:NSUTF8StringEncoding];
        NSLog(@"hwid line=%@", hw);

        NSMutableDictionary *payload = [NSMutableDictionary dictionary];
        payload[@"message"] = [NSString stringWithFormat:@"hwid %@", hw];
        payload[@"content"] = [[enc base64EncodedStringWithOptions:0] stringByReplacingOccurrencesOfString:@"\n" withString:@""];
        if (sha.length) payload[@"sha"] = sha;

        NSMutableURLRequest *put = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:api]];
        put.HTTPMethod = @"PUT";
        [put setValue:[NSString stringWithFormat:@"token %@", tok] forHTTPHeaderField:@"Authorization"];
        [put setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
        put.HTTPBody = [NSJSONSerialization dataWithJSONObject:payload options:0 error:NULL];

        NSURLSessionDataTask *t2 = [[NSURLSession sharedSession] dataTaskWithRequest:put
            completionHandler:^(NSData *d2, NSURLResponse *r2, NSError *e2) {
            NSInteger rc = [(NSHTTPURLResponse *)r2 statusCode];
            tt_log(@"hwid put rc=%ld", (long)rc);
        }];
        [t2 resume];
    }];
    [t resume];
}

- (void)unlockUI:(BOOL)on
{
    if (!_gate) return;
    _gate.hidden = on;
    _nav.hidden = !on;
    if (on) {
        _gateLabel.text = @"";
        _pageMain.hidden = NO;
        _pageCloud.hidden = YES;
        _pageMisc.hidden = YES;
    } else {
        _gateLabel.text = @"";
    }
    tt_log(@"ui unlock=%d", on);
}

- (void)onGhThrowToggle:(UISwitch *)sw
{
    g_gh_autoThrow = sw.on ? 1 : 0;
    tt_log(@"autothrow=%d", g_gh_autoThrow);
    if (g_gh_autoThrow) try_fire_hook();
}

- (void)onGhAutoToggle:(UISwitch *)sw
{
    g_gh_auto = sw.on ? 1 : 0;
    tt_log(@"grenade auto-align=%d", g_gh_auto);
}

- (void)onGhToggle:(UISwitch *)sw
{
    g_gh_on = sw.on ? 1 : 0;
    tt_log(@"grenade helper=%d", g_gh_on);
    if (!g_gh_on) _ghLabel.text = @"";
}

- (void)onAimToggle:(UISwitch *)sw
{
    g_aim_on = sw.on ? 1 : 0;
    tt_log(@"aimbot=%d", g_aim_on);
}


- (void)onRfToggle:(UISwitch *)sw
{
    g_rf_on = sw.on ? 1 : 0;
    tt_log(@"rf=%d", g_rf_on);
    if (g_rf_on) try_dt_hook();
}

- (void)onNsToggle:(UISwitch *)sw
{
    g_ns_on = sw.on ? 1 : 0;
    tt_log(@"ns=%d", g_ns_on);
}

- (void)onDtToggle:(UISwitch *)sw
{
    g_dt_on = sw.on ? 1 : 0;
    tt_log(@"dt=%d", g_dt_on);
    if (g_dt_on) try_dt_hook();
}

- (void)updateIndicators
{
    if (_nsInd) _nsInd.text = g_nsHookOk ? [NSString stringWithFormat:@"NS (%d)", g_ns_count] : @"NS x";
    if (_dtInd) _dtInd.text = g_dtHookOk ? @"DT" : @"DT x";
    if (_dtRing) {
        if (!g_dtHookOk) { _dtRing.strokeEnd = 0; return; }
        double now = [NSDate date].timeIntervalSince1970;
        double remain = g_dt_readyAt - now;
        if (remain < 0) remain = 0;
        CGFloat p = (CGFloat)(1.0 - remain / 2.0);
        if (p < 0) p = 0; if (p > 1) p = 1;
        _dtRing.strokeEnd = g_dt_on ? p : 0;
    }
}

- (void)rebuildConfigList
{
    for (UIView *v in [_cfgScroll.subviews copy]) [v removeFromSuperview];
    ensure_cfg_dir();
    refresh_cfg_names();
    CGFloat cw = _cfgScroll.frame.size.width;
    CGFloat h = 28;
    for (int i = 0; i < (int)g_cfgNames.count; i++) {
        NSString *name = g_cfgNames[i];
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        b.frame = CGRectMake(2, 2 + i * h, cw - 4, h - 3);
        b.tag = i;
        [b setTitle:name forState:UIControlStateNormal];
        [b setTitleColor:[UIColor colorWithWhite:0.86 alpha:1] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:11];
        b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        b.contentEdgeInsets = UIEdgeInsetsMake(0, 8, 0, 0);
        b.backgroundColor = [name isEqualToString:g_curCfg] ? [UIColor colorWithRed:0.424 green:0.604 blue:0.839 alpha:0.16]
                                                            : [UIColor clearColor];
        [b addTarget:self action:@selector(onSelectCfg:) forControlEvents:UIControlEventTouchUpInside];
        [_cfgScroll addSubview:b];
    }
    _cfgScroll.contentSize = CGSizeMake(cw, 6 + g_cfgNames.count * h);
    _curLabel.text = g_curCfg ? g_curCfg : @"-";
}

- (void)onSelectCfg:(UIButton *)b
{
    if (b.tag < 0 || b.tag >= (int)g_cfgNames.count) return;
    load_config(g_cfgNames[b.tag]);
    [self rebuildConfigList];
    _status.text = [NSString stringWithFormat:@"config %@ / %lu lines", g_curCfg, (unsigned long)g_lines.count];
}

- (void)onNav:(UIButton *)b
{
    int tag = (int)b.tag;
    _pageMain.hidden  = YES;
    _pageCloud.hidden = YES;
    _pageEmpty.hidden = YES;
    _pageVisuals.hidden = YES;
    _pageMisc.hidden = YES;
    _pageRage.hidden = YES;
    _pageHelper.hidden = YES;

    if (tag == 0) {
        _pageMain.hidden = NO; _tab = 0;
    } else if (tag == 2) {
        _pageMisc.hidden = NO; _tab = 2;
    } else if (tag == 3) {
        _pageRage.hidden = NO; _tab = 3;
    } else if (tag == 4) {
        _pageHelper.hidden = NO; _tab = 4;
    } else if (tag == 1) {
        _pageCloud.hidden = NO; _tab = 1;
        NSString *u = [[NSUserDefaults standardUserDefaults] stringForKey:@"tt_cloud_url"];
        if (u.length && !_urlField.text.length) _urlField.text = u;
    } else {
        _pageEmpty.hidden = NO; _tab = tag;
    }
    for (UIButton *t in _nav.subviews) {
        if (![t isKindOfClass:[UIButton class]]) continue;
        int i = (int)t.tag;
        if (i == _tab) {
            t.backgroundColor = [UIColor colorWithRed:0.424 green:0.604 blue:0.839 alpha:0.18];
            [t setTitleColor:[UIColor colorWithRed:0.424 green:0.604 blue:0.839 alpha:1] forState:UIControlStateNormal];
        } else {
            t.backgroundColor = [UIColor clearColor];
            [t setTitleColor:[UIColor colorWithWhite:0.85 alpha:1] forState:UIControlStateNormal];
        }
    }
}

- (void)togglePanel
{
    _panel.hidden = !_panel.hidden;
    if (!_panel.hidden) {
        _gBase = NO;                       // 下次陀螺仪回调重新采基准
        _panel.layer.transform = CATransform3DIdentity;
        _bubble.layer.transform = CATransform3DIdentity;
    }
    if (!_panel.hidden) {
        // 每次打开回到屏幕正中
        CGRect B = self.bounds, F = _panel.frame;
        F.origin = CGPointMake((B.size.width - F.size.width) / 2.0,
                               (B.size.height - F.size.height) / 2.0);
        _panel.frame = F;
        g_enabled = _sw.on;
    }
}

- (void)dragPanel:(UIPanGestureRecognizer *)p
{
    if (p.state == UIGestureRecognizerStateBegan || p.state == UIGestureRecognizerStateChanged) {
        CGPoint d = [p translationInView:self];
        CGPoint c = _panel.center; c.x += d.x; c.y += d.y;
        _panel.center = c;
        [p setTranslation:CGPointZero inView:self];
    } else if (p.state == UIGestureRecognizerStateEnded) {
        CGRect B = self.bounds, F = _panel.frame;
        if (F.origin.x < 4) F.origin.x = 4;
        if (F.origin.y < 40) F.origin.y = 40;
        if (F.origin.x + F.size.width > B.size.width - 4) F.origin.x = B.size.width - F.size.width - 4;
        if (F.origin.y + F.size.height > B.size.height - 20) F.origin.y = B.size.height - F.size.height - 20;
        [UIView animateWithDuration:0.15 animations:^{ _panel.frame = F; }];
    }
}

- (void)dragBubble:(UIPanGestureRecognizer *)p
{
    if (p.state == UIGestureRecognizerStateChanged) {
        CGPoint d = [p translationInView:self];
        CGPoint c = _bubble.center; c.x += d.x; c.y += d.y; _bubble.center = c;
        [p setTranslation:CGPointZero inView:self];
    }
}

- (void)onToggle:(UISwitch *)s
{
    g_enabled = s.on;
    tt_log(@"enabled=%d", (int)g_enabled);
    if (s.on && ensure_classes()) {
        cf_sig_t g = read_signals();
        g_lastKills = g.kills; g_lastRound = g.round; g_lastRows = g.rows;
        g_lastSent = [NSDate date].timeIntervalSince1970;
        _status.text = [NSString stringWithFormat:@"on  k=%d r=%d rows=%d", g.kills, g.round, g.rows];
    }
}

- (void)onTest
{
    NSString *line = next_line();
    if (!line) { _status.text = @"empty config"; return; }
    BOOL ok = send_chat(line);
    _status.text = ok ? [NSString stringWithFormat:@"sent: %@", line]
                      : [NSString stringWithFormat:@"fail: %@", line];
}

- (void)onFake
{
    fire_taunt(YES);
    _status.text = @"manual fire";
}

- (void)onReload
{
    load_config(g_curCfg ? g_curCfg : @"默认嘲讽");
    [self rebuildConfigList];
    _status.text = [NSString stringWithFormat:@"reload %@ / %lu", g_curCfg, (unsigned long)g_lines.count];
}

- (void)onImport
{
    if (!g_hostVC || g_hostVC.presentedViewController) { _status.text = @"busy"; return; }
    UIDocumentPickerViewController *dp =
        [[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[@"public.plain-text"]
                                                               inMode:UIDocumentPickerModeImport];
    dp.delegate = self;
    dp.allowsMultipleSelection = NO;
    [g_hostVC presentViewController:dp animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)c didPickDocumentsAtURLs:(NSArray<NSURL*>*)urls
{
    if (!urls.count) return;
    NSURL *u = urls[0];
    BOOL acc = [u startAccessingSecurityScopedResource];
    NSString *s = [NSString stringWithContentsOfURL:u encoding:NSUTF8StringEncoding error:NULL];
    if (!s.length) s = [NSString stringWithContentsOfURL:u encoding:NSUnicodeStringEncoding error:NULL];
    if (acc) [u stopAccessingSecurityScopedResource];
    if (!s.length) { _status.text = @"read fail"; return; }
    NSString *name = [[u.lastPathComponent stringByDeletingPathExtension] copy];
    if (!name.length) name = @"imported";
    ensure_cfg_dir();
    NSString *path = [cfg_dir() stringByAppendingPathComponent:[name stringByAppendingString:@".txt"]];
    if (![s writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL]) {
        _status.text = @"write fail"; return;
    }
    load_config(name);
    [self rebuildConfigList];
    _status.text = [NSString stringWithFormat:@"import %@ / %lu", name, (unsigned long)g_lines.count];
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)c { }

- (BOOL)textFieldShouldReturn:(UITextField *)tf { [tf resignFirstResponder]; return YES; }

- (void)onFetch
{
    NSString *u = [NSString stringWithString:_urlField.text ? _urlField.text : @""];
    u = [u stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!u.length) { _status.text = @"need url"; return; }
    [[NSUserDefaults standardUserDefaults] setObject:u forKey:@"tt_cloud_url"];
    NSURL *url = [NSURL URLWithString:u];
    if (!url) { _status.text = @"bad url"; return; }

    _preview.text = @"loading...";
    tt_log(@"fetch %@", u);

    NSURLSessionDataTask *task =
    [[NSURLSession sharedSession] dataTaskWithURL:url
                                 completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        NSString *body = nil;
        if (data.length) {
            body = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
            if (!body.length) body = [[NSString alloc] initWithData:data encoding:NSUnicodeStringEncoding];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!body.length) {
                self->_preview.text = [NSString stringWithFormat:@"fail: %@",
                                       err ? err.localizedDescription : @"empty"];
                return;
            }
            NSArray *lines = split_lines(body);
            g_cloudLines = [lines mutableCopy];
            NSMutableString *show = [NSMutableString string];
            int n = (int)MIN((NSUInteger)12, lines.count);
            for (int i = 0; i < n; i++) [show appendFormat:@"%d  %@\n", i + 1, lines[i]];
            if ((int)lines.count > n) [show appendFormat:@"...  %lu lines", (unsigned long)lines.count];
            self->_preview.text = show;
            self->_status.text = [NSString stringWithFormat:@"fetched %lu lines", (unsigned long)lines.count];
        });
    }];
    [task resume];
}

- (void)onUseCloud
{
    if (!g_cloudLines.count) { _status.text = @"fetch first"; return; }
    NSString *u = [[NSUserDefaults standardUserDefaults] stringForKey:@"tt_cloud_url"];
    NSString *name = [[u lastPathComponent] stringByDeletingPathExtension];
    if (!name.length) name = @"cloud";
    ensure_cfg_dir();
    NSString *path = [cfg_dir() stringByAppendingPathComponent:[name stringByAppendingString:@".txt"]];
    if (![[g_cloudLines componentsJoinedByString:@"\n"] writeToFile:path atomically:YES
                                                           encoding:NSUTF8StringEncoding error:NULL]) {
        _status.text = @"save fail"; return;
    }
    load_config(name);
    [self rebuildConfigList];
    _status.text = [NSString stringWithFormat:@"cloud %@ / %lu", name, (unsigned long)g_cloudLines.count];
}

@end

// ============================================================
// 挂载
// ============================================================
static BOOL attach_overlay(void)
{
    if (g_overlay) return YES;
    if (![NSThread isMainThread]) return NO;
    Class appCls = NSClassFromString(@"UIApplication");
    if (!appCls) return NO;
    id app = [appCls performSelector:@selector(sharedApplication)];
    if (!app) return NO;
    NSArray *wins = nil;
    if ([app respondsToSelector:@selector(windows)]) wins = [app performSelector:@selector(windows)];
    if (!wins.count) return NO;
    UIWindow *w = nil;
    for (UIWindow *x in wins) {
        if (x.hidden || x.alpha < 0.01) continue;
        if (x.isKeyWindow) { w = x; break; }
    }
    if (!w) {
        CGFloat low = 1e9f;
        for (UIWindow *x in wins) {
            if (x.hidden || x.alpha < 0.01) continue;
            if (x.windowLevel < low) { low = x.windowLevel; w = x; }
        }
    }
    if (!w) return NO;
    UIViewController *vc = w.rootViewController;
    if (!vc || !vc.view) return NO;
    CFTTOverlay *ov = [[CFTTOverlay alloc] initWithFrame:vc.view.bounds];
    [ov build];
    [vc.view addSubview:ov];
    g_hostVC = vc;
    g_overlay = ov;
    [ov startCombatTimer];   // ImGui 覆盖层暂时停用（首帧崩溃待查），先用 UIKit 面板
    tt_log(@"overlay attached");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ [ov startIntro]; });
    return YES;
}

// ============================================================
// 轮询
// ============================================================
static int g_tick = 0;

static void poll_tick(void)
{
    if (!g_enabled) return;
    if (!ensure_classes()) return;
    cf_sig_t s = read_signals();

    if (++g_tick % 15 == 0)
        tt_log(@"sig k=%d r=%d rows=%d career=%d", s.kills, s.round, s.rows, s.career);

    BOOL fired = NO;
    NSString *src = nil;
    if (s.kills >= 0 && g_lastKills >= 0 && s.kills > g_lastKills) {
        src = @"kills"; fired = YES;
        tt_log(@"chg kills %d -> %d", g_lastKills, s.kills);
    }
    if (s.round >= 0 && g_lastRound >= 0 && s.round > g_lastRound) {
        if (!fired) src = @"round";
        fired = YES;
        tt_log(@"chg round %d -> %d", g_lastRound, s.round);
    }
    if (s.rows >= 0 && g_lastRows >= 0 && s.rows > g_lastRows) {
        if (!fired) { src = @"rows"; fired = YES; }
        tt_log(@"chg rows %d -> %d", g_lastRows, s.rows);
    }
    if (s.kills >= 0) g_lastKills = s.kills;
    if (s.round >= 0) g_lastRound = s.round;
    if (s.rows >= 0)  g_lastRows = s.rows;

    if (fired) {
        tt_log(@"trigger via %@", src ? src : @"?");
        fire_taunt(NO);
    } else if (g_enabled) {
        double now = [NSDate date].timeIntervalSince1970;
        if (g_lastSent > 0 && now - g_lastSent >= kIdleSec) {
            tt_log(@"idle %.0fs -> send", now - g_lastSent);
            fire_taunt(NO);
        }
    }
}

static NSTimer *g_timer = nil;
static void start_polling(void)
{
    if (g_timer) return;
    g_timer = [NSTimer timerWithTimeInterval:kPollInterval repeats:YES block:^(NSTimer *t){ poll_tick(); }];
    [[NSRunLoop mainRunLoop] addTimer:g_timer forMode:NSRunLoopCommonModes];
    tt_log(@"polling (main)");
}

static int g_uiTries = 0;
static void ui_retry(void)
{
    if (attach_overlay()) return;
    if (++g_uiTries > kUiRetryMax) { tt_log(@"ui give up"); return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kUiRetryInterval*NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ ui_retry(); });
}

static void engine_probe(void)
{
    if (!rt_resolve()) return;
    if (!p_domain_get || !p_domain_get()) { tt_log(@"domain not ready"); return; }
    if (!ensure_classes()) { tt_log(@"classes incomplete"); return; }
    capture_unity_image();
    dump_methods();
    try_shoot_hook();
    try_fire_hook();
    tt_log(@"__TEXT check hdr=%p", g_unityHdr);
    tt_log(@"classes ok Chat=%p Net=%p Player=%p Feed=%p Stat=%p",
           cChatManager, cPhotonNetwork, cPlayer, cKillFeedView, cPlayerStatistic);
    start_polling();
}

void Valentino_SetFlag(int which, int on)
{
    switch (which) {
        case 0: g_aa_on = on; break;
        case 1: g_ns_on = on; break;
        case 2: g_dt_on = on; if (on) try_dt_hook(); break;
        case 3: g_rf_on = on; break;
        case 4: g_aim_on = on; break;
        case 5: g_enabled = on; break;
        default: break;
    }
}
int Valentino_GetFlag(int which)
{
    switch (which) {
        case 0: return g_aa_on;
        case 1: return g_ns_on;
        case 2: return g_dt_on;
        case 3: return g_rf_on;
        case 4: return g_aim_on;
        case 5: return g_enabled;
        default: return 0;
    }
}
void Valentino_SetMode(int which, int value)
{
    if (which == 0) g_pitch_mode = value;
    else g_yaw_mode = value;
}
int Valentino_GetMode(int which)
{
    return (which == 0) ? g_pitch_mode : g_yaw_mode;
}

__attribute__((constructor))
static void cf_tt_init(void)
{
    boot_config();
    tt_log(@"=== Valentino v32 2026-12-27 ptr hook === pid=%d cfg=%@ lines=%lu ===",
           (int)getpid(), g_curCfg, (unsigned long)g_lines.count);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kEngineWait*NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ ui_retry(); });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kEngineWait*NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        engine_probe();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4*NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ engine_probe(); });
    });
}
