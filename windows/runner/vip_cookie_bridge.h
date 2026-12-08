#ifndef BILIPURE_VIP_COOKIE_BRIDGE_H_
#define BILIPURE_VIP_COOKIE_BRIDGE_H_

#include <flutter/binary_messenger.h>
#include <windows.h>

class VipCookieBridge;

VipCookieBridge* CreateVipCookieBridge(flutter::BinaryMessenger* messenger,
                                       HWND parent);
void DestroyVipCookieBridge(VipCookieBridge* bridge);

#endif
