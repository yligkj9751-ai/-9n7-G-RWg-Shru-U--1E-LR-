// Valentino — Dear ImGui + Metal 液态玻璃界面
#include "valentino_glass.h"
#include "imgui.h"
#include "imgui_impl_metal.h"
#import  <UIKit/UIKit.h>
#import  <Metal/Metal.h>
#import  <QuartzCore/CAMetalLayer.h>

// ---- 与 CFTrafficTalk.m 共享的开关索引 ----
enum { kFlagAA = 0, kFlagNS, kFlagDT, kFlagRF, kFlagAim, kFlagTrash };

static int  g_open = 0;
static int  g_tab  = 0;
static float g_anim = 0.0f;
static id<MTLDevice>              g_dev = nil;
static id<MTLCommandQueue>        g_queue = nil;
static CAMetalLayer              *g_layer = nil;
static UIView                    *g_host = nil;
static CADisplayLink             *g_link = nil;
static int                        g_inited = 0;

// ---------------- 渲染节拍 ----------------
@interface ValentinoTicker : NSObject
@end
@implementation ValentinoTicker
- (void)tick:(CADisplayLink *)l { RenderFrame(); }
@end
static void RenderFrame(void);

void ValentinoUI_SetOpen(int on) { g_open = on ? 1 : 0; if (on) g_anim = 0.0f; }
int  ValentinoUI_IsOpen(void) { return g_open; }

// ---------------- 触摸视图 ----------------
@interface ValentinoTouchView : UIView
@end

@implementation ValentinoTouchView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event
{
    return g_open ? self : nil;
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event
{
    CGPoint p = [[touches anyObject] locationInView:self];
    ValentinoUI_Touch((float)p.x, (float)p.y, 1);
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event
{
    CGPoint p = [[touches anyObject] locationInView:self];
    ValentinoUI_TouchMove((float)p.x, (float)p.y);
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event
{
    CGPoint p = [[touches anyObject] locationInView:self];
    ValentinoUI_Touch((float)p.x, (float)p.y, 0);
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event
{
    ValentinoUI_Touch(0, 0, 0);
}
@end

// ---------------- 液态玻璃绘制 ----------------
static void DrawGlass(ImDrawList *dl, ImVec2 a, ImVec2 b, float rounding)
{
    ImU32 top = IM_COL32(255, 255, 255, 34);
    ImU32 bot = IM_COL32(255, 255, 255, 6);
    dl->AddRectFilledMultiColor(a, b, top, top, bot, bot, rounding);
    dl->AddRect(a, b, IM_COL32(255, 255, 255, 46), rounding, 0, 1.2f);
    // 顶部高光
    dl->AddRectFilled(ImVec2(a.x + 1, a.y + 1), ImVec2(b.x - 1, a.y + 3),
                      IM_COL32(255, 255, 255, 70), rounding);
    // 雨滴
    for (int i = 0; i < 26; i++) {
        float fx = a.x + fmodf((float)(i * 37 + 11), (b.x - a.x));
        float fy = a.y + fmodf((float)(i * 61 + 23), (b.y - a.y));
        dl->AddCircleFilled(ImVec2(fx, fy), 1.4f + (i % 3), IM_COL32(255, 255, 255, 16));
    }
}

static void RowToggle(const char *label, int flag)
{
    bool v = Valentino_GetFlag(flag) != 0;
    ImGui::PushStyleVar(ImGuiStyleVar_FrameRounding, 6.0f);
    if (ImGui::Checkbox(label, &v)) Valentino_SetFlag(flag, v ? 1 : 0);
    ImGui::PopStyleVar();
}

static void DrawMenu()
{
    if (!g_open) return;
    ImGuiIO &io = ImGui::GetIO();
    ImVec2 win = ImVec2(360.0f, 470.0f);
    ImGui::SetNextWindowSize(win, ImGuiCond_Always);
    ImVec2 pos = ImVec2((io.DisplaySize.x - win.x) * 0.5f,
                        (io.DisplaySize.y - win.y) * 0.5f - 30.0f + (1.0f - g_anim) * 18.0f);
    ImGui::SetNextWindowPos(pos, ImGuiCond_Always);
    ImGui::SetNextWindowBgAlpha(0.0f);

    ImGuiWindowFlags fl = ImGuiWindowFlags_NoTitleBar | ImGuiWindowFlags_NoResize |
                          ImGuiWindowFlags_NoMove | ImGuiWindowFlags_NoCollapse |
                          ImGuiWindowFlags_NoScrollbar;
    ImGui::Begin("##valentino", nullptr, fl);

    ImVec2 p0 = ImGui::GetWindowPos();
    ImVec2 p1 = ImVec2(p0.x + win.x, p0.y + win.y);
    ImDrawList *dl = ImGui::GetWindowDrawList();
    DrawGlass(dl, p0, p1, 14.0f);

    ImGui::SetCursorPos(ImVec2(16, 12));
    ImGui::TextColored(ImVec4(0.42f, 0.60f, 0.84f, 1.0f), "VALENTINO");

    ImGui::SetCursorPos(ImVec2(16, 46));
    if (ImGui::BeginTabBar("##tabs")) {
        if (ImGui::BeginTabItem("TrashTalk")) { g_tab = 0; ImGui::EndTabItem(); }
        if (ImGui::BeginTabItem("Anti-Aim")) { g_tab = 1; ImGui::EndTabItem(); }
        if (ImGui::BeginTabItem("Ragebot")) { g_tab = 2; ImGui::EndTabItem(); }
        ImGui::EndTabBar();
    }

    ImGui::SetCursorPos(ImVec2(16, 84));
    ImGui::BeginChild("##body", ImVec2(win.x - 32, win.y - 104), false);
    if (g_tab == 0) {
        ImGui::TextDisabled("TrashTalk");
        ImGui::Separator();
        RowToggle("启用 TrashTalk", kFlagTrash);
        ImGui::TextDisabled("配置与导入在 UIKit 版保留");
    } else if (g_tab == 1) {
        RowToggle("Anti-Aim", kFlagAA);
        static int pm = 2, ym = 1;
        const char *pnames[] = { "UP", "ZERO", "DOWN", "RAND", "CUST" };
        for (int i = 0; i < 5; i++) {
            if (i) ImGui::SameLine();
            if (ImGui::Button(pnames[i], ImVec2(56, 26)) && pm != i) { pm = i; Valentino_SetMode(0, i); }
        }
        const char *ynames[] = { "STATIC", "BACK", "JITTER", "SPIN" };
        for (int i = 0; i < 4; i++) {
            if (i) ImGui::SameLine();
            if (ImGui::Button(ynames[i], ImVec2(72, 26)) && ym != i) { ym = i; Valentino_SetMode(1, i); }
        }
    } else {
        RowToggle("No Spread", kFlagNS);
        RowToggle("Double Tap", kFlagDT);
        RowToggle("Rapid Fire", kFlagRF);
        RowToggle("Aimbot", kFlagAim);
    }
    ImGui::EndChild();

    ImGui::SetCursorPos(ImVec2(16, win.y - 34));
    if (ImGui::Button("关闭", ImVec2(80, 26))) g_open = 0;

    ImGui::End();
}

// ---------------- 渲染 ----------------
static void RenderFrame(void)
{
    if (!g_layer || !g_dev) return;
    @autoreleasepool {
        CGFloat sc = g_host.window.screen.scale ?: [UIScreen mainScreen].scale;
        CGSize sz = g_host.bounds.size;
        g_layer.drawableSize = CGSizeMake(sz.width * sc, sz.height * sc);

        id<CAMetalDrawable> dr = [g_layer nextDrawable];
        if (!dr) return;

        MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
        rpd.colorAttachments[0].texture = dr.texture;
        rpd.colorAttachments[0].loadAction = MTLLoadActionClear;
        rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
        rpd.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0);

        ImGui_ImplMetal_NewFrame(rpd);
        ImGui::NewFrame();

        g_anim += 0.08f;
        if (g_anim > 1.0f) g_anim = 1.0f;
        DrawMenu();

        ImGui::Render();
        id<MTLCommandBuffer> cb = [g_queue commandBuffer];
        id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rpd];
        ImGui_ImplMetal_RenderDrawData(ImGui::GetDrawData(), cb, enc);
        [enc endEncoding];
        [cb presentDrawable:dr];
        [cb commit];
    }
}

void ValentinoUI_Start(void *hostView)
{
    if (g_inited || !hostView) return;
    g_inited = 1;
    g_host = (__bridge UIView *)hostView;
    g_dev = MTLCreateSystemDefaultDevice();
    if (!g_dev) { NSLog(@"Valentino: 无 Metal 设备"); return; }
    g_queue = [g_dev newCommandQueue];

    ValentinoTouchView *tv = [[ValentinoTouchView alloc] initWithFrame:g_host.bounds];
    tv.backgroundColor = [UIColor clearColor];
    tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [g_host addSubview:tv];

    g_layer = [CAMetalLayer layer];
    g_layer.device = g_dev;
    g_layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
    g_layer.opaque = NO;
    g_layer.framebufferOnly = YES;
    g_layer.frame = tv.bounds;
    [tv.layer addSublayer:g_layer];

    IMGUI_CHECKVERSION();
    ImGui::CreateContext();
    ImGuiIO &io = ImGui::GetIO();
    io.IniFilename = nullptr;
    io.DisplaySize = ImVec2(tv.bounds.size.width, tv.bounds.size.height);
    ImGui::StyleColorsDark();

    ImGui_ImplMetal_Init(g_dev);

    MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
    ImGui_ImplMetal_CreatePipelines(rpd);

    g_link = [CADisplayLink displayLinkWithTarget:[[ValentinoTicker alloc] init]
                                         selector:@selector(tick:)];
    [g_link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    g_link.preferredFramesPerSecond = 60;
    NSLog(@"Valentino: 启动完成（等待渲染绑定）");
}

void ValentinoUI_Touch(float x, float y, int down)
{
    ImGuiIO &io = ImGui::GetIO();
    io.AddMousePosEvent(x, y);
    io.AddMouseButtonEvent(0, down != 0);
}

void ValentinoUI_TouchMove(float x, float y)
{
    ImGui::GetIO().AddMousePosEvent(x, y);
}

void ValentinoUI_Stop(void) { }
