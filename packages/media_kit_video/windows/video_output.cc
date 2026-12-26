// This file is a part of media_kit
// (https://github.com/media-kit/media-kit).
//
// Copyright © 2021 & onwards, Hitesh Kumar Saini <saini123hitesh@gmail.com>.
// All rights reserved.
// Use of this source code is governed by MIT license that can be found in the
// LICENSE file.

#include "video_output.h"

#include <algorithm>

// Limit the frame size to 1080p in software rendering.
// This is for performance reasons & to avoid allocating too much memory.
#define SW_RENDERING_MAX_WIDTH 1920
#define SW_RENDERING_MAX_HEIGHT 1080
#define SW_RENDERING_PIXEL_BUFFER_SIZE \
  (SW_RENDERING_MAX_WIDTH) * (SW_RENDERING_MAX_HEIGHT) * (4)

VideoOutput::VideoOutput(int64_t handle,
                         VideoOutputConfiguration configuration,
                         flutter::PluginRegistrarWindows* registrar,
                         ThreadPool* thread_pool_ref)
    : handle_(reinterpret_cast<mpv_handle*>(handle)),
      width_(configuration.width),
      height_(configuration.height),
      configuration_(configuration),
      registrar_(registrar),
      thread_pool_ref_(thread_pool_ref) {
  // The constructor must be invoked through the thread pool, because
  // |ANGLESurfaceManager| & libmpv render context creation can conflict with
  // the existing |Render| or |Resize| calls from another |VideoOutput|
  // instances (which will result in access violation).
  auto future = thread_pool_ref_->Post([&]() {
    mpv_set_option_string(handle_, "video-sync", "audio");
    mpv_set_option_string(handle_, "video-timing-offset", "0");
    // First try to initialize video playback with hardware acceleration &
    // |ANGLESurfaceManager|, use S/W API as fallback.
    auto is_hardware_acceleration_enabled = false;
    // Attempt to use H/W rendering.
    if (configuration.enable_hardware_acceleration) {
      try {
        // OpenGL context needs to be set before |mpv_render_context_create|.
        surface_manager_ = std::make_unique<ANGLESurfaceManager>(
            static_cast<int32_t>(width_.value_or(1)),
            static_cast<int32_t>(height_.value_or(1)));
        surface_manager_->MakeCurrent(true);
        Resize(width_.value_or(1), height_.value_or(1));
        mpv_opengl_init_params gl_init_params{
            [](auto, auto name) {
              return reinterpret_cast<void*>(eglGetProcAddress(name));
            },
            nullptr,
        };
        mpv_render_param params[] = {
            {MPV_RENDER_PARAM_API_TYPE, MPV_RENDER_API_TYPE_OPENGL},
            {MPV_RENDER_PARAM_OPENGL_INIT_PARAMS, &gl_init_params},
            {MPV_RENDER_PARAM_INVALID, nullptr},
        };
        // Create render context.
        if (mpv_render_context_create(&render_context_, handle_, params) == 0) {
          mpv_render_context_set_update_callback(
              render_context_,
              [](void* context) {
                // Notify Flutter that a new frame is available. The actual
                // rendering will take place in the |Render| method, which will
                // be called by Flutter on the render thread.
                auto that = reinterpret_cast<VideoOutput*>(context);
                that->NotifyRender();
              },
              reinterpret_cast<void*>(this));
          // Set flag to true, indicating that H/W rendering is supported.
          is_hardware_acceleration_enabled = true;
          std::cout << "media_kit: VideoOutput: Using H/W rendering."
                    << std::endl;
        }
      } catch (...) {
        // Do nothing.
        // Likely received an |std::runtime_error| from |ANGLESurfaceManager|,
        // which indicates that H/W rendering is not supported.
      }
    }
    if (!is_hardware_acceleration_enabled) {
      std::cout << "media_kit: VideoOutput: Using S/W rendering." << std::endl;
      // Allocate a "large enough" buffer ahead of time.
      pixel_buffer_ =
          std::make_unique<uint8_t[]>(SW_RENDERING_PIXEL_BUFFER_SIZE);
      Resize(width_.value_or(1), height_.value_or(1));
      mpv_render_param params[] = {
          {MPV_RENDER_PARAM_API_TYPE, MPV_RENDER_API_TYPE_SW},
          {MPV_RENDER_PARAM_INVALID, nullptr},
      };
      if (mpv_render_context_create(&render_context_, handle_, params) == 0) {
        mpv_render_context_set_update_callback(
            render_context_,
            [](void* context) {
              // Notify Flutter that a new frame is available. The actual
              // rendering will take place in the |Render| method, which will be
              // called by Flutter on the render thread.
              auto that = reinterpret_cast<VideoOutput*>(context);
              that->NotifyRender();
            },
            reinterpret_cast<void*>(this));
      }
    }
  });
  future.wait();
}

VideoOutput::~VideoOutput() {
  destroyed_ = true;
  {
    std::lock_guard<std::mutex> life_lock(lifetime_state_->mutex);
    lifetime_state_->alive = false;
  }
  // Wait for any already-queued tasks on thread_pool_ref_ to observe
  // destroyed_ == true and finish before unregistering/clearing textures.
  thread_pool_ref_->Post([]() {}).wait();
  int64_t texture_id = 0;
  {
    std::lock_guard<std::mutex> lock(textures_mutex_);
    texture_id = texture_id_.load();
    texture_id_ = 0;
  }
  auto promise = std::promise<void>();
  if (texture_id) {
    registrar_->texture_registrar()->UnregisterTexture(
        texture_id, [&, id = texture_id]() {
          // Add one more task into the thread pool queue & exit the destructor
          // only when it gets executed. This will ensure that all the tasks
          // posted to the thread pool i.e. render or resize before this are
          // executed (and won't reference the dead object anymore), most
          // notably |CheckAndResize| & |Render|.
          auto future = thread_pool_ref_->Post([&, id]() {
            std::cout << "media_kit: VideoOutput: Free Texture: " << id
                      << std::endl;
            std::cout << "VideoOutput::~VideoOutput: "
                      << reinterpret_cast<int64_t>(handle_) << std::endl;
            std::lock_guard<std::mutex> lock(textures_mutex_);
            texture_variants_.clear();
            // H/W
            textures_.clear();
            // S/W
            pixel_buffer_textures_.clear();
            // Free (call destructor) |ANGLESurfaceManager| through the thread
            // pool. This will ensure synchronized EGL or ANGLE usage & won't
            // conflict with |Render| or |CheckAndResize| of other
            // |VideoOutput|s.
            surface_manager_.reset(nullptr);
            promise.set_value();
          });
        });
    promise.get_future().wait();
  } else {
    thread_pool_ref_
        ->Post([&]() {
          std::lock_guard<std::mutex> lock(textures_mutex_);
          texture_variants_.clear();
          textures_.clear();
          pixel_buffer_textures_.clear();
          surface_manager_.reset(nullptr);
        })
        .wait();
  }

  auto free_future = thread_pool_ref_->Post(
      [render_context = render_context_]() {
        mpv_render_context_free(render_context);
      });
  // Make sure the old render context is fully released before the manager's
  // lifecycle worker can create a new one on the same mpv handle.
  free_future.wait();
  if (render_context_ != nullptr && handle_ != nullptr) {
    // mpv_render_context_free() returns once the VO is uninitialized, but the
    // core thread may still be completing the queued kill_video_async()
    // callback whose error_on_track() deselects the current video track.
    // A synchronous client API call locks mpctx->dispatch, which waits for
    // that queued work to finish so a later track re-selection on the new
    // render context cannot race with it.
    char* vid = mpv_get_property_string(handle_, "vid");
    if (vid != nullptr) {
      mpv_free(vid);
    }
  }
}

void VideoOutput::NotifyRender() {
  if (destroyed_) {
    return;
  }
  thread_pool_ref_->Post([this]() { CheckAndResize(); });
  thread_pool_ref_->Post([this]() { Render(false, false); });
}

void VideoOutput::Render(bool force_redraw, bool resized) {
  if (destroyed_ || render_context_ == nullptr) {
    return;
  }
  const int64_t texture_id = texture_id_.load();
  if (!texture_id) {
    return;
  }

  // Resize replaced the texture; only reproduce a frame this output has
  // already rendered. A cold output with no rendered frame must wait for
  // mpv's real first-frame callback instead of reporting a black texture.
  if (force_redraw && !has_rendered_any_frame_) {
    return;
  }
  bool rendered = false;
  bool redraw_only = false;
  auto query_redraw_only = [this]() {
    mpv_render_frame_info info{};
    mpv_render_param param{MPV_RENDER_PARAM_NEXT_FRAME_INFO, &info};
    if (mpv_render_context_get_info(render_context_, param) == 0) {
      return (info.flags & MPV_RENDER_FRAME_INFO_REDRAW) != 0;
    }
    return false;
  };
  try {
    // H/W: mpv_render_* must be called with the ANGLE context current, which
    // Draw makes current under the surface mutex.
    if (surface_manager_ != nullptr) {
      surface_manager_->Draw([&]() {
        if (!force_redraw) {
          // Without an available frame (cold start / buffering before decode)
          // this must not render or report readiness.
          const uint64_t flags = mpv_render_context_update(render_context_);
          if ((flags & MPV_RENDER_UPDATE_FRAME) == 0) {
            return;
          }
          redraw_only = query_redraw_only();
        }
        mpv_opengl_fbo fbo{
            0,
            surface_manager_->width(),
            surface_manager_->height(),
            0,
        };
        mpv_render_param params[]{
            {MPV_RENDER_PARAM_OPENGL_FBO, &fbo},
            {MPV_RENDER_PARAM_INVALID, nullptr},
        };
        if (mpv_render_context_render(render_context_, params) >= 0) {
          rendered = true;
        }
      });
    }
    // S/W
    if (pixel_buffer_ != nullptr) {
      if (!force_redraw) {
        const uint64_t flags = mpv_render_context_update(render_context_);
        if ((flags & MPV_RENDER_UPDATE_FRAME) == 0) {
          return;
        }
        redraw_only = query_redraw_only();
      }
      int32_t size[]{0, 0};
      {
        std::lock_guard<std::mutex> lock(textures_mutex_);
        auto it = pixel_buffer_textures_.find(texture_id);
        if (it == pixel_buffer_textures_.end()) {
          return;
        }
        size[0] = static_cast<int32_t>(it->second->width);
        size[1] = static_cast<int32_t>(it->second->height);
      }
      auto pitch = 4 * size[0];
      mpv_render_param params[]{
          {MPV_RENDER_PARAM_SW_SIZE, size},
          {MPV_RENDER_PARAM_SW_FORMAT, "rgb0"},
          {MPV_RENDER_PARAM_SW_STRIDE, &pitch},
          {MPV_RENDER_PARAM_SW_POINTER, pixel_buffer_.get()},
          {MPV_RENDER_PARAM_INVALID, nullptr},
      };
      if (mpv_render_context_render(render_context_, params) >= 0) {
        rendered = true;
      }
    }
  } catch (...) {
    // Never let exceptions cross the worker thread boundary.
    return;
  }
  if (!rendered || destroyed_) {
    return;
  }
  // A redraw-only frame before any decoded video frame can be an empty
  // clear/redraw during decoder or VO reconfiguration. Consume it without
  // declaring the texture ready, and wait for a real decoded frame.
  if (!force_redraw && redraw_only && !has_rendered_any_frame_) {
    return;
  }
  if (!force_redraw) {
    has_rendered_any_frame_ = true;
  }
  try {
    // Notify Flutter that a new frame is available.
    registrar_->texture_registrar()->MarkTextureFrameAvailable(texture_id);
  } catch (...) {
    // Prevent any redundant exceptions if the texture is unregistered etc.
  }
  if (!destroyed_ && callbacks_ready_.load() &&
      last_reported_texture_id_ != texture_id) {
    last_reported_texture_id_ = texture_id;
    std::function<void(int64_t, bool)> callback;
    {
      std::lock_guard<std::mutex> callback_lock(callbacks_mutex_);
      callback = frame_rendered_callback_;
    }
    if (callback) {
      try {
        callback(texture_id, resized);
      } catch (...) {
        // Plugin dispatch failures must not crash the render worker.
      }
    }
  }
}

void VideoOutput::SetTextureUpdateCallback(
    std::function<void(int64_t, int64_t, int64_t)> callback) {
  {
    std::lock_guard<std::mutex> lock(callbacks_mutex_);
    texture_update_callback_ = callback;
  }
  if (callback) {
    callback(texture_id_, GetVideoWidth(), GetVideoHeight());
  }
}

void VideoOutput::SetFrameRenderedCallback(
    std::function<void(int64_t, bool)> callback) {
  std::lock_guard<std::mutex> lock(callbacks_mutex_);
  frame_rendered_callback_ = std::move(callback);
}

void VideoOutput::EnableRenderCallbacks() {
  callbacks_ready_ = true;
  thread_pool_ref_->Post([this]() {
    if (destroyed_) {
      return;
    }
    CheckAndResize();
    // If a frame was already rendered before callbacks became ready (for
    // example the immediate update raised while attaching to a paused mpv),
    // redraw it into the current texture and report that texture once. If no
    // frame was rendered yet, only consume a genuinely available frame; cold
    // buffering with no decoded frame stays silent so the cover remains.
    if (has_rendered_any_frame_) {
      Render(true, false);
    } else {
      Render(false, false);
    }
  });
}

void VideoOutput::SetSize(std::optional<int64_t> width,
                          std::optional<int64_t> height) {
  thread_pool_ref_->Post([this, width, height]() {
    if (destroyed_) {
      return;
    }
    if (width.has_value()) {
      // H/W
      if (surface_manager_ != nullptr) {
        width_ = width.value();
      }
      // S/W
      if (pixel_buffer_ != nullptr) {
        // Limit width if software rendering is being used.
        width_ = std::clamp(width.value(), static_cast<int64_t>(0),
                            static_cast<int64_t>(SW_RENDERING_MAX_WIDTH));
      }
    } else {
      width_ = std::nullopt;
    }
    if (height.has_value()) {
      // H/W
      if (surface_manager_ != nullptr) {
        height_ = height.value();
      }
      // S/W
      if (pixel_buffer_ != nullptr) {
        // Limit height if software rendering is being used.
        height_ = std::clamp(height.value(), static_cast<int64_t>(0),
                             static_cast<int64_t>(SW_RENDERING_MAX_HEIGHT));
      }
    } else {
      height_ = std::nullopt;
    }
  });
}

void VideoOutput::RequestResize() {
  thread_pool_ref_->Post([this]() {
    if (destroyed_) {
      return;
    }
    CheckAndResize();
  });
}

void VideoOutput::CheckAndResize() {
  if (destroyed_) {
    return;
  }
  // Check if a new texture with different dimensions is needed.
  auto required_width = GetVideoWidth(), required_height = GetVideoHeight();
  if (required_width < 1 || required_height < 1) {
    // Invalid.
    return;
  }
  int64_t current_width = -1, current_height = -1;
  if (surface_manager_ != nullptr) {
    current_width = surface_manager_->width();
    current_height = surface_manager_->height();
  }
  if (pixel_buffer_ != nullptr) {
    std::lock_guard<std::mutex> lock(textures_mutex_);
    auto it = pixel_buffer_textures_.find(texture_id_.load());
    if (it == pixel_buffer_textures_.end()) {
      return;
    }
    current_width = it->second->width;
    current_height = it->second->height;
  }
  // Currently rendered video output dimensions.
  // Either H/W or S/W rendered.
  assert(current_width > 0);
  assert(current_height > 0);
  if (required_width == current_width && required_height == current_height) {
    // No creation of new texture required.
    return;
  }
  Resize(required_width, required_height);
}

void VideoOutput::Resize(int64_t required_width, int64_t required_height) {
  if (destroyed_) {
    return;
  }
  std::cout << required_width << " " << required_height << std::endl;
  // Unregister previously registered texture & delete underlying objects.
  int64_t old_texture_id = 0;
  {
    std::lock_guard<std::mutex> lock(textures_mutex_);
    old_texture_id = texture_id_.load();
    texture_id_ = 0;
  }
  if (old_texture_id) {
    registrar_->texture_registrar()->UnregisterTexture(
        old_texture_id,
        [state = lifetime_state_, this, id = old_texture_id]() {
          if (id) {
            std::lock_guard<std::mutex> life_lock(state->mutex);
            if (!state->alive) {
              return;
            }
            std::cout << "media_kit: VideoOutput: Free Texture: " << id
                      << std::endl;
            std::lock_guard<std::mutex> lock(textures_mutex_);
            if (destroyed_) {
              return;
            }
            if (texture_variants_.find(id) != texture_variants_.end()) {
              texture_variants_.erase(id);
            }
            // H/W
            if (textures_.find(id) != textures_.end()) {
              textures_.erase(id);
            }
            // S/W
            if (pixel_buffer_textures_.find(id) !=
                pixel_buffer_textures_.end()) {
              pixel_buffer_textures_.erase(id);
            }
          }
        });
  }
  if (destroyed_) {
    return;
  }
  // H/W
  if (surface_manager_ != nullptr) {
    std::unique_ptr<FlutterDesktopGpuSurfaceDescriptor> texture;
    {
      // Lock order: textures_mutex_ -> ANGLESurfaceManager::mutex_.
      std::lock_guard<std::mutex> lock(textures_mutex_);
      // Destroy internal ID3D11Texture2D & EGLSurface & create new with updated
      // dimensions while preserving previous EGLDisplay & EGLContext.
      surface_manager_->SetSize(static_cast<int32_t>(required_width),
                                static_cast<int32_t>(required_height));
      texture = std::make_unique<FlutterDesktopGpuSurfaceDescriptor>();
      texture->struct_size = sizeof(FlutterDesktopGpuSurfaceDescriptor);
      texture->handle = surface_manager_->handle();
      texture->width = texture->visible_width = surface_manager_->width();
      texture->height = texture->visible_height = surface_manager_->height();
      texture->release_context = nullptr;
      texture->release_callback = [](void*) {};
      texture->format = kFlutterDesktopPixelFormatBGRA8888;
    }
    auto* descriptor = texture.get();
    auto texture_variant =
        std::make_unique<flutter::TextureVariant>(flutter::GpuSurfaceTexture(
            kFlutterDesktopGpuSurfaceTypeDxgiSharedHandle,
            [this, descriptor](auto, auto)
                -> FlutterDesktopGpuSurfaceDescriptor* {
              std::unique_lock<std::mutex> lock(
                  textures_mutex_, std::try_to_lock);
              // Resize/destruction may hold textures_mutex_ while waiting for
              // ANGLE. Keep serving the previously registered descriptor and
              // let the next raster callback retry instead of stalling
              // Flutter's raster thread behind the render worker.
              if (!lock.owns_lock()) {
                // Never hand out a raw descriptor without the mutex that
                // protects its lifetime in |textures_|; skip this raster
                // update and let the next callback retry.
                return nullptr;
              }
              const int64_t active_id = texture_id_.load();
              if (destroyed_ || !active_id || surface_manager_ == nullptr) {
                return nullptr;
              }
              auto it = textures_.find(active_id);
              if (it == textures_.end() || it->second.get() != descriptor) {
                return nullptr;
              }
              surface_manager_->TryRead();
              return it->second.get();
            }));
    // Register new texture before publishing texture_id_ so Flutter's raster
    // thread never observes an ID missing from textures_.
    const int64_t new_texture_id =
        registrar_->texture_registrar()->RegisterTexture(texture_variant.get());
    std::cout << "media_kit: VideoOutput: Create Texture: " << new_texture_id
              << std::endl;
    {
      std::lock_guard<std::mutex> lock(textures_mutex_);
      textures_.emplace(std::make_pair(new_texture_id, std::move(texture)));
      texture_variants_.emplace(
          std::make_pair(new_texture_id, std::move(texture_variant)));
      texture_id_ = new_texture_id;
    }
    // Notify public texture update callback.
    {
      std::function<void(int64_t, int64_t, int64_t)> callback;
      {
        std::lock_guard<std::mutex> callback_lock(callbacks_mutex_);
        callback = texture_update_callback_;
      }
      if (callback) {
        callback(new_texture_id, required_width, required_height);
      }
    }
    // Resize replaced the texture; reproduce the already-rendered paused frame
    // into the new surface. A cold output with no rendered frame returns early
    // inside Render(true) and waits for mpv's first real frame callback.
    Render(true, true);
  }
  // S/W
  if (pixel_buffer_ != nullptr) {
    auto pixel_buffer_texture = std::make_unique<FlutterDesktopPixelBuffer>();
    pixel_buffer_texture->buffer = pixel_buffer_.get();
    pixel_buffer_texture->width = required_width;
    pixel_buffer_texture->height = required_height;
    pixel_buffer_texture->release_context = nullptr;
    pixel_buffer_texture->release_callback = [](void*) {};
    auto* descriptor = pixel_buffer_texture.get();
    auto texture_variant = std::make_unique<flutter::TextureVariant>(
        flutter::PixelBufferTexture(
            [this, descriptor](auto, auto) -> FlutterDesktopPixelBuffer* {
              std::lock_guard<std::mutex> lock(textures_mutex_);
              const int64_t active_id = texture_id_.load();
              if (destroyed_ || !active_id) {
                return nullptr;
              }
              auto it = pixel_buffer_textures_.find(active_id);
              if (it == pixel_buffer_textures_.end() ||
                  it->second.get() != descriptor) {
                return nullptr;
              }
              return it->second.get();
            }));
    // Register new texture before publishing texture_id_ so Flutter's raster
    // thread never observes an ID missing from pixel_buffer_textures_.
    const int64_t new_texture_id =
        registrar_->texture_registrar()->RegisterTexture(texture_variant.get());
    std::cout << "media_kit: VideoOutput: Create Texture: " << new_texture_id
              << std::endl;
    {
      std::lock_guard<std::mutex> lock(textures_mutex_);
      pixel_buffer_textures_.emplace(
          std::make_pair(new_texture_id, std::move(pixel_buffer_texture)));
      texture_variants_.emplace(
          std::make_pair(new_texture_id, std::move(texture_variant)));
      texture_id_ = new_texture_id;
    }
    // Notify public texture update callback.
    {
      std::function<void(int64_t, int64_t, int64_t)> callback;
      {
        std::lock_guard<std::mutex> callback_lock(callbacks_mutex_);
        callback = texture_update_callback_;
      }
      if (callback) {
        callback(new_texture_id, required_width, required_height);
      }
    }
    Render(true, true);
  }
}

int64_t VideoOutput::GetVideoWidth() {
  // Fixed width.
  if (width_) {
    return width_.value();
  }
  // Video resolution dependent width.
  int64_t width = 0;
  int64_t height = 0;

  mpv_node params{};
  if (mpv_get_property(handle_, "video-out-params", MPV_FORMAT_NODE, &params) <
      0) {
    return 0;
  }

  int64_t dw = 0, dh = 0, rotate = 0;
  if (params.format == MPV_FORMAT_NODE_MAP) {
    for (int32_t i = 0; i < params.u.list->num; i++) {
      char* key = params.u.list->keys[i];
      auto value = params.u.list->values[i];
      if (value.format == MPV_FORMAT_INT64) {
        if (strcmp(key, "dw") == 0) {
          dw = value.u.int64;
        }
        if (strcmp(key, "dh") == 0) {
          dh = value.u.int64;
        }
        if (strcmp(key, "rotate") == 0) {
          rotate = value.u.int64;
        }
      }
    }
    mpv_free_node_contents(&params);
  }

  width = rotate == 0 || rotate == 180 ? dw : dh;
  height = rotate == 0 || rotate == 180 ? dh : dw;

  if (pixel_buffer_ != nullptr) {
    // Make sure |width| & |height| fit between |SW_RENDERING_MAX_WIDTH| &
    // |SW_RENDERING_MAX_HEIGHT| while maintaining aspect-ratio.
    if (width >= SW_RENDERING_MAX_WIDTH) {
      return SW_RENDERING_MAX_WIDTH;
    }
    if (height >= SW_RENDERING_MAX_HEIGHT && height > 0) {
      return static_cast<int64_t>(static_cast<double>(width) / height *
                                  SW_RENDERING_MAX_HEIGHT);
    }
  }

  return width;
}

int64_t VideoOutput::GetVideoHeight() {
  // Fixed height.
  if (height_) {
    return height_.value();
  }
  // Video resolution dependent height.
  int64_t width = 0;
  int64_t height = 0;

  mpv_node params{};
  if (mpv_get_property(handle_, "video-out-params", MPV_FORMAT_NODE, &params) <
      0) {
    return 0;
  }

  int64_t dw = 0, dh = 0, rotate = 0;
  if (params.format == MPV_FORMAT_NODE_MAP) {
    for (int32_t i = 0; i < params.u.list->num; i++) {
      char* key = params.u.list->keys[i];
      auto value = params.u.list->values[i];
      if (value.format == MPV_FORMAT_INT64) {
        if (strcmp(key, "dw") == 0) {
          dw = value.u.int64;
        }
        if (strcmp(key, "dh") == 0) {
          dh = value.u.int64;
        }
        if (strcmp(key, "rotate") == 0) {
          rotate = value.u.int64;
        }
      }
    }
    mpv_free_node_contents(&params);
  }

  width = rotate == 0 || rotate == 180 ? dw : dh;
  height = rotate == 0 || rotate == 180 ? dh : dw;

  if (pixel_buffer_ != NULL) {
    // Make sure |width| & |height| fit between |SW_RENDERING_MAX_WIDTH| &
    // |SW_RENDERING_MAX_HEIGHT| while maintaining aspect-ratio.
    if (height >= SW_RENDERING_MAX_HEIGHT) {
      return SW_RENDERING_MAX_HEIGHT;
    }
    if (width >= SW_RENDERING_MAX_WIDTH && width > 0) {
      return static_cast<int64_t>(static_cast<double>(height) / width *
                                  SW_RENDERING_MAX_WIDTH);
    }
  }

  return height;
}
