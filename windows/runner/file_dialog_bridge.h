#ifndef BILIPURE_FILE_DIALOG_BRIDGE_H_
#define BILIPURE_FILE_DIALOG_BRIDGE_H_

#include <flutter/binary_messenger.h>
#include <windows.h>

class FileDialogBridge;

constexpr UINT kWmFileDialogBridgeDone = WM_APP + 0x41;

FileDialogBridge* CreateFileDialogBridge(flutter::BinaryMessenger* messenger,
                                         HWND parent);
void HandleFileDialogBridgeMessage(FileDialogBridge* bridge);
void DestroyFileDialogBridge(FileDialogBridge* bridge);

#endif  // BILIPURE_FILE_DIALOG_BRIDGE_H_
