// Valentino — ImGui + Metal 液态玻璃（左导航 / 右内容 / 支持中文 / 可拖动）
#include "valentino_glass.h"
#include "imgui.h"
#include "imgui_impl_metal.h"
#import <UIKit/UIKit.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>

enum { kFlagAA=0, kFlagNS, kFlagDT, kFlagRF, kFlagAim, kFlagTrash };

static int   g_open=0, g_tab=0;
static float g_anim=0.f;
static id<MTLDevice> g_dev=nil;
static id<MTLCommandQueue> g_queue=nil;
static CAMetalLayer *g_layer=nil;
static UIView *g_host=nil;
static CADisplayLink *g_link=nil;
static int g_inited=0;

static void RenderFrame(void);

@interface ValentinoTicker : NSObject
@end
@implementation ValentinoTicker
- (void)tick:(CADisplayLink*)l { RenderFrame(); }
@end

void ValentinoUI_SetOpen(int on){ g_open = on?1:0; if(on) g_anim=0.f; }
int  ValentinoUI_IsOpen(void){ return g_open; }

@interface ValentinoTouchView : UIView
@end
@implementation ValentinoTouchView
- (UIView*)hitTest:(CGPoint)p withEvent:(UIEvent*)e { return g_open ? self : nil; }
- (void)touchesBegan:(NSSet<UITouch*>*)t withEvent:(UIEvent*)e {
    CGPoint p=[[t anyObject] locationInView:self]; ValentinoUI_Touch((float)p.x,(float)p.y,1); }
- (void)touchesMoved:(NSSet<UITouch*>*)t withEvent:(UIEvent*)e {
    CGPoint p=[[t anyObject] locationInView:self]; ValentinoUI_TouchMove((float)p.x,(float)p.y); }
- (void)touchesEnded:(NSSet<UITouch*>*)t withEvent:(UIEvent*)e {
    CGPoint p=[[t anyObject] locationInView:self]; ValentinoUI_Touch((float)p.x,(float)p.y,0); }
- (void)touchesCancelled:(NSSet<UITouch*>*)t withEvent:(UIEvent*)e { ValentinoUI_Touch(0,0,0); }
@end

// ---------------- 玻璃绘制 ----------------
static void DrawGlass(ImDrawList* dl, ImVec2 a, ImVec2 b, float r)
{
    dl->AddRectFilledMultiColor(a,b,IM_COL32(200,215,255,38),IM_COL32(200,215,255,24),
                                IM_COL32(160,180,230,10),IM_COL32(160,180,230,16));
    dl->AddRect(a,b,IM_COL32(255,255,255,52),r,0,1.2f);
    dl->AddRectFilled(ImVec2(a.x+1,a.y+1),ImVec2(b.x-1,a.y+3),IM_COL32(255,255,255,72),r);
    for(int i=0;i<30;i++){
        float fx=a.x+fmodf((float)(i*37+11),(b.x-a.x));
        float fy=a.y+fmodf((float)(i*53+29),(b.y-a.y));
        dl->AddCircleFilled(ImVec2(fx,fy),1.3f+(i%3),IM_COL32(255,255,255,18));
    }
}

// ---------------- 小部件 ----------------
static void Toggle(const char* label,int flag)
{
    bool v = Valentino_GetFlag(flag)!=0;
    ImGui::PushStyleVar(ImGuiStyleVar_FrameRounding,6.f);
    if(ImGui::Checkbox(label,&v)) Valentino_SetFlag(flag, v?1:0);
    ImGui::PopStyleVar();
    ImGui::SameLine(); ImGui::TextDisabled(v?"ON":"OFF");
}

static void TabButton(const char* name,int idx)
{
    bool sel = (g_tab==idx);
    if(sel) ImGui::PushStyleColor(ImGuiCol_Button, ImVec4(0.42f,0.60f,0.84f,0.30f));
    else    ImGui::PushStyleColor(ImGuiCol_Button, ImVec4(1,1,1,0.06f));
    if(ImGui::Button(name,ImVec2(-1,34))) g_tab=idx;
    ImGui::PopStyleColor();
    ImGui::Spacing();
}

// ---------------- 菜单 ----------------
static void DrawMenu()
{
    if(!g_open) return;
    ImGuiIO& io = ImGui::GetIO();
    float W=io.DisplaySize.x, H=io.DisplaySize.y;
    float ww = W*0.86f; if (ww > 520.f) ww = 520.f;
    float hh = H*0.66f; if (hh > 460.f) hh = 460.f;
    ImVec2 win(ww, hh);
    static ImVec2 pos(-1,-1);
    if(pos.x<0) pos=ImVec2((W-win.x)*0.5f,(H-win.y)*0.5f);
    if(pos.x+win.x>W) pos.x=W-win.x-8; if(pos.y+win.y>H) pos.y=H-win.y-24;
    if(pos.x<0) pos.x=0; if(pos.y<0) pos.y=0;

    ImGui::SetNextWindowPos(pos,ImGuiCond_Always);
    ImGui::SetNextWindowSize(win,ImGuiCond_Always);
    ImGui::SetNextWindowBgAlpha(0.f);
    ImGuiWindowFlags fl=ImGuiWindowFlags_NoTitleBar|ImGuiWindowFlags_NoResize|
                        ImGuiWindowFlags_NoCollapse|ImGuiWindowFlags_NoScrollbar|
                        ImGuiWindowFlags_NoScrollWithMouse;
    ImGui::Begin("##valentino",nullptr,fl);

    ImVec2 p0=ImGui::GetWindowPos();
    ImVec2 p1(p0.x+win.x,p0.y+win.y);
    DrawGlass(ImGui::GetWindowDrawList(),p0,p1,16.f);

    // 拖动：标题栏区域
    ImGui::SetCursorPos(ImVec2(0,0));
    ImGui::InvisibleButton("##drag",ImVec2(win.x,44));
    if(ImGui::IsItemActive()){ pos.x += io.MouseDelta.x; pos.y += io.MouseDelta.y; }
    ImGui::SetCursorPos(ImVec2(18,12));
    ImGui::TextColored(ImVec4(0.42f,0.60f,0.84f,1.f),"VALENTINO");
    ImGui::SetCursorPos(ImVec2(win.x-56,10));
    if(ImGui::Button("×",ImVec2(34,26))) g_open=0;

    // 左导航
    float navW=120.f;
    ImGui::SetCursorPos(ImVec2(14,54));
    ImGui::BeginChild("##nav",ImVec2(navW,win.y-72),false);
    TabButton("TrashTalk",0);
    TabButton("Anti-Aim",1);
    TabButton("Ragebot",2);
    ImGui::EndChild();

    // 右内容
    ImGui::SetCursorPos(ImVec2(navW+26,54));
    ImGui::BeginChild("##body",ImVec2(win.x-navW-40,win.y-72),false);
    if(g_tab==0){
        ImGui::TextDisabled("垃圾话");
        ImGui::Separator();
        Toggle("启用 TrashTalk",kFlagTrash);
        ImGui::TextWrapped("配置、导入在原生面板里保留");
    } else if(g_tab==1){
        Toggle("启用 Anti-Aim",kFlagAA);
        ImGui::Separator();
        static int pm=-1,ym=-1;
        if(pm<0) pm=Valentino_GetMode(0); if(ym<0) ym=Valentino_GetMode(1);
        ImGui::Text("PITCH");
        const char* pn[]={"UP","ZERO","DOWN","RAND","CUST"};
        for(int i=0;i<5;i++){
            if(i) ImGui::SameLine();
            if(pm==i) ImGui::PushStyleColor(ImGuiCol_Button,ImVec4(0.42f,0.60f,0.84f,0.35f));
            if(ImGui::Button(pn[i],ImVec2(58,30))&&pm!=i){pm=i;Valentino_SetMode(0,i);}
            if(pm==i) ImGui::PopStyleColor();
        }
        ImGui::Spacing(); ImGui::Text("YAW");
        const char* yn[]={"STATIC","BACK","JITTER","SPIN"};
        for(int i=0;i<4;i++){
            if(i) ImGui::SameLine();
            if(ym==i) ImGui::PushStyleColor(ImGuiCol_Button,ImVec4(0.42f,0.60f,0.84f,0.35f));
            if(ImGui::Button(yn[i],ImVec2(74,30))&&ym!=i){ym=i;Valentino_SetMode(1,i);}
            if(ym==i) ImGui::PopStyleColor();
        }
    } else {
        ImGui::TextDisabled("Ragebot");
        ImGui::Separator();
        Toggle("无扩散 (No Spread)",kFlagNS);
        Toggle("Double Tap",kFlagDT);
        Toggle("速射 (Rapid Fire)",kFlagRF);
        Toggle("Aimbot",kFlagAim);
    }
    ImGui::EndChild();

    ImGui::End();
}

// ---------------- 渲染 ----------------
static void RenderFrame(void)
{
    if(!g_layer||!g_dev||!g_host) return;
    @autoreleasepool {
        CGFloat sc = g_host.window.screen.scale ?: [UIScreen mainScreen].scale;
        CGSize sz = g_host.bounds.size;
        g_layer.frame = CGRectMake(0,0,sz.width,sz.height);
        g_layer.drawableSize = CGSizeMake(sz.width*sc, sz.height*sc);

        id<CAMetalDrawable> dr=[g_layer nextDrawable];
        if(!dr) return;
        MTLRenderPassDescriptor* rpd=[MTLRenderPassDescriptor renderPassDescriptor];
        rpd.colorAttachments[0].texture=dr.texture;
        rpd.colorAttachments[0].loadAction=MTLLoadActionClear;
        rpd.colorAttachments[0].storeAction=MTLStoreActionStore;
        rpd.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,0);

        ImGui_ImplMetal_NewFrame(rpd);
        ImGuiIO& io=ImGui::GetIO();
        io.DisplaySize=ImVec2(sz.width,sz.height);
        io.DeltaTime=1.0f/60.0f;
        ImGui::NewFrame();
        g_anim+=0.09f; if(g_anim>1.f) g_anim=1.f;
        DrawMenu();
        ImGui::Render();

        id<MTLCommandBuffer> cb=[g_queue commandBuffer];
        id<MTLRenderCommandEncoder> enc=[cb renderCommandEncoderWithDescriptor:rpd];
        ImGui_ImplMetal_RenderDrawData(ImGui::GetDrawData(),cb,enc);
        [enc endEncoding];
        [cb presentDrawable:dr];
        [cb commit];
    }
}

void ValentinoUI_Start(void* hostView)
{
    if(g_inited||!hostView) return;
    g_inited=1;
    g_host=(__bridge UIView*)hostView;

    g_dev=MTLCreateSystemDefaultDevice();
    if(!g_dev){ NSLog(@"Valentino: no metal device"); return; }
    g_queue=[g_dev newCommandQueue];

    ValentinoTouchView* tv=[[ValentinoTouchView alloc] initWithFrame:g_host.bounds];
    tv.backgroundColor=[UIColor clearColor];
    tv.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    [g_host addSubview:tv];

    g_layer=[CAMetalLayer layer];
    g_layer.device=g_dev;
    g_layer.pixelFormat=MTLPixelFormatBGRA8Unorm;
    g_layer.opaque=NO;
    g_layer.framebufferOnly=YES;
    g_layer.frame=tv.bounds;
    [tv.layer addSublayer:g_layer];

    IMGUI_CHECKVERSION();
    ImGui::CreateContext();
    ImGuiIO& io=ImGui::GetIO();
    io.IniFilename=nullptr;
    io.LogFilename=nullptr;
    io.BackendFlags|=ImGuiBackendFlags_HasMouseCursors;
    ImGui::StyleColorsDark();
    ImGuiStyle& st=ImGui::GetStyle();
    st.WindowRounding=16.f; st.FrameRounding=8.f; st.ItemSpacing=ImVec2(8,10);
    st.Colors[ImGuiCol_Text]=ImVec4(0.92f,0.94f,1.f,1.f);
    st.Colors[ImGuiCol_TextDisabled]=ImVec4(0.60f,0.64f,0.72f,1.f);

    // 中文字体
    const char* fonts[]={
        "/System/Library/Fonts/PingFang.ttc",
        "/System/Library/Fonts/Hiragino Sans GB.ttc",
        "/System/Library/Fonts/STHeiti Light.ttc"
    };
    ImFontConfig cfg; cfg.OversampleH=cfg.OversampleV=1; cfg.PixelSnapH=true;
    ImFont* f=nullptr;
    for(int i=0;i<3&&!f;i++){
        FILE*fp=fopen(fonts[i],"rb");
        if(fp){ fclose(fp); f=io.Fonts->AddFontFromFileTTF(fonts[i],18.f,&cfg,io.Fonts->GetGlyphRangesChineseSimplifiedCommon()); }
    }
    if(!f) io.Fonts->AddFontDefault();

    ImGui_ImplMetal_Init(g_dev);
    ImGui_ImplMetal_CreateDeviceObjects(g_dev);

    g_link=[CADisplayLink displayLinkWithTarget:[[ValentinoTicker alloc] init] selector:@selector(tick:)];
    [g_link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    g_link.preferredFramesPerSecond=60;
    NSLog(@"Valentino UI up");
}

void ValentinoUI_Touch(float x,float y,int down)
{
    ImGuiIO& io=ImGui::GetIO();
    io.AddMousePosEvent(x,y);
    io.AddMouseButtonEvent(0,down!=0);
}
void ValentinoUI_TouchMove(float x,float y)
{
    ImGui::GetIO().AddMousePosEvent(x,y);
}
void ValentinoUI_Stop(void){}
