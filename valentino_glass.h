#ifndef VALENTINO_GLASS_H
#define VALENTINO_GLASS_H
#ifdef __cplusplus
extern "C" {
#endif

// 启动 ImGui + Metal 液态玻璃界面（挂到 hostView 上）
void ValentinoUI_Start(void *hostView);
void ValentinoUI_Stop(void);
// 触摸转发：x/y 为点坐标，down=1 按下，0 抬起
void ValentinoUI_Touch(float x, float y, int down);
void ValentinoUI_TouchMove(float x, float y);
void ValentinoUI_SetOpen(int on);
int  ValentinoUI_IsOpen(void);

// 由 CFTrafficTalk.m 提供：flag 索引见 valentino_glass.mm 里的 kFlag*
extern void Valentino_SetFlag(int which, int on);
extern int  Valentino_GetFlag(int which);
extern void Valentino_SetMode(int which, int value);
extern int  Valentino_GetMode(int which);

#ifdef __cplusplus
}
#endif
#endif
