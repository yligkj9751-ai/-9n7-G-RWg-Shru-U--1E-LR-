#ifndef ESPBOX_H
#define ESPBOX_H
#ifdef __cplusplus
extern "C" {
#endif
void ESPBoxStart(void);
void ESPBoxStop(void);
void ESPBoxSetEnabled(int on);
#ifdef __cplusplus
}
#endif
#endif
