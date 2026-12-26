// This file is a part of media_kit
// (https://github.com/media-kit/media-kit).
//
// Copyright © 2021 & onwards, Hitesh Kumar Saini <saini123hitesh@gmail.com>.
// All rights reserved.
// Use of this source code is governed by MIT license that can be found in the
// LICENSE file.

#ifndef VIDEO_OUTPUT_H_
#define VIDEO_OUTPUT_H_

#include <optional>

#include <client.h>
#include <render.h>
#include <render_gl.h>

#include <atomic>
#include <future>
#include <memory>
#include <mutex>

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/standard_method_codec.h>

#include "angle_surface_manager.h"
#include "thread_pool.h"

typedef struct _VideoOutputConfiguration {
  std::optional<int64_t> width;
  std::optional<int64_t> height;
  bool enable_hardware_acceleration;

  _VideoOutputConfiguration(std::optional<int64_t> width = std::nullopt,
                            std::optional<int64_t> height = std::nullopt,
                            bool enable_hardware_acceleration = true)
      : width(width),
        height(height),
        enable_hardware_acceleration(enable_hardware_acceleration) {}
} VideoOutputConfiguration;

class VideoOutput {
 public:
  int64_t texture_id() const { return texture_id_.load(); }
  int64_t width() const {
    const int64_t id = texture_id_.load();
    // H/W
    if (surface_manager_ != nullptr && id) {
      return surface_manager_->width();
    }
    // S/W
    if (pixel_buffer_ != nullptr && id) {
      std::lock_guard<std::mutex> lock(textures_mutex_);
      auto it = pixel_buffer_textures_.find(id);
      if (it != pixel_buffer_textures_.end()) {
        return it->second->width;
      }
    }
    return width_.value_or(1);
  }
  int64_t height() const {
    const int64_t id = texture_id_.load();
    // H/W
    if (surface_manager_ != nullptr && id) {
      return surface_manager_->height();
    }
    // S/W
    if (pixel_buffer_ != nullptr && id) {
      std::lock_guard<std::mutex> lock(textures_mutex_);
      auto it = pixel_buffer_textures_.find(id);
      if (it != pixel_buffer_textures_.end()) {
        return it->second->height;
      }
    }
    return height_.value_or(1);
  }

  VideoOutput(int64_t handle,
              VideoOutputConfiguration configuration,
              flutter::PluginRegistrarWindows* registrar,
              ThreadPool* thread_pool_ref);

  ~VideoOutput();

  void SetTextureUpdateCallback(
      std::function<void(int64_t, int64_t, int64_t)> callback);

  void SetFrameRenderedCallback(
      std::function<void(int64_t, bool)> callback);

  // Installs the plugin callbacks and re-checks for an already available
  // frame (for example a paused stream attached to a new render context).
  void EnableRenderCallbacks();

  void SetSize(std::optional<int64_t> width, std::optional<int64_t> height);

  // Re-runs the size check once on the render worker (used when the stream is
  // paused and SetSize alone would not produce a new frame to trigger Resize).
  void RequestResize();

 private:
  void NotifyRender();

  // |force_redraw| is used after a resize on an already-rendered stream so a
  // paused frame is copied into the newly registered texture without waiting
  // for a new decoded frame. It never reports a frame before one was ever
  // rendered by this output. |resized| tells the FrameRendered callback that
  // the texture was recreated (initial report otherwise).
  void Render(bool force_redraw = false, bool resized = false);

  void CheckAndResize();

  void Resize(int64_t required_width, int64_t required_height);

  int64_t GetVideoWidth();

  int64_t GetVideoHeight();

  std::optional<int64_t> height_ = std::nullopt;
  std::optional<int64_t> width_ = std::nullopt;
  VideoOutputConfiguration configuration_ = VideoOutputConfiguration{};

  mpv_handle* handle_ = nullptr;
  mpv_render_context* render_context_ = nullptr;
  std::atomic<int64_t> texture_id_{0};
  flutter::PluginRegistrarWindows* registrar_ = nullptr;
  ThreadPool* thread_pool_ref_ = nullptr;
  // For preventing any asynchronous operations (primarily texture objects
  // deletion after unregister in |Resize|) access this object after
  // destruction.
  struct LifetimeState {
    std::mutex mutex;
    bool alive = true;
  };
  std::shared_ptr<LifetimeState> lifetime_state_ =
      std::make_shared<LifetimeState>();
  std::atomic<bool> destroyed_{false};

  mutable std::mutex textures_mutex_ = std::mutex();

  std::unordered_map<int64_t, std::unique_ptr<flutter::TextureVariant>>
      texture_variants_ = {};

  // H/W rendering.

  std::unique_ptr<ANGLESurfaceManager> surface_manager_ = nullptr;
  std::unordered_map<int64_t,
                     std::unique_ptr<FlutterDesktopGpuSurfaceDescriptor>>
      textures_ = {};

  // S/W rendering.

  std::unique_ptr<uint8_t[]> pixel_buffer_ = nullptr;
  std::unordered_map<int64_t, std::unique_ptr<FlutterDesktopPixelBuffer>>
      pixel_buffer_textures_ = {};

  // Public notifier. This is called when a new texture is registered & texture
  // ID is changed. Only happens when video output resolution changes.
  std::function<void(int64_t, int64_t, int64_t)> texture_update_callback_ =
      [](int64_t, int64_t, int64_t) {};

  // Fired at most once per registered texture ID after an actual frame was
  // rendered into it. |resized| is true when the frame was copied after a
  // texture re-creation (Resize/SetSize). The plugin marshals it to Dart's
  // main thread.
  std::function<void(int64_t, bool)> frame_rendered_callback_ =
      [](int64_t, bool) {};

  // Protects the std::function callback fields while the lifecycle thread
  // installs them and the render worker may already be processing the update
  // callback raised during render-context creation.
  std::mutex callbacks_mutex_ = std::mutex();

  // Set once both callbacks are installed so update callbacks raised during
  // render-context creation are not reported before the plugin can observe the
  // first rendered frame.
  std::atomic<bool> callbacks_ready_{false};
  bool has_rendered_any_frame_ = false;
  int64_t last_reported_texture_id_ = 0;
};

#endif  // VIDEO_OUTPUT_H_
