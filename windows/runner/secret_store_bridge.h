#ifndef BILIPURE_SECRET_STORE_BRIDGE_H_
#define BILIPURE_SECRET_STORE_BRIDGE_H_

#include <flutter/binary_messenger.h>

class SecretStoreBridge;

SecretStoreBridge* CreateSecretStoreBridge(flutter::BinaryMessenger* messenger);
void DestroySecretStoreBridge(SecretStoreBridge* bridge);

#endif  // BILIPURE_SECRET_STORE_BRIDGE_H_
