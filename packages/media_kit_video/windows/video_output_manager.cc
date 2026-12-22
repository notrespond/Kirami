// This file is a part of media_kit
// (https://github.com/media-kit/media-kit).
//
// Copyright © 2021 & onwards, Hitesh Kumar Saini <saini123hitesh@gmail.com>.
// All rights reserved.
// Use of this source code is governed by MIT license that can be found in the
// LICENSE file.

#include "video_output_manager.h"

#include <vector>

VideoOutputManager::VideoOutputManager(
    flutter::PluginRegistrarWindows* registrar)
    : registrar_(registrar) {
  lifecycle_thread_ = std::thread([this]() { LifecycleWorkerLoop(); });
}

void VideoOutputManager::EnqueueLifecycleTask(std::function<void()> task) {
  {
    std::lock_guard<std::mutex> lock(lifecycle_mutex_);
    lifecycle_tasks_.push_back(std::move(task));
  }
  lifecycle_condition_.notify_one();
}

void VideoOutputManager::LifecycleWorkerLoop() {
  for (;;) {
    std::function<void()> task;
    {
      std::unique_lock<std::mutex> lock(lifecycle_mutex_);
      lifecycle_condition_.wait(lock, [this]() {
        return lifecycle_stopping_ || !lifecycle_tasks_.empty();
      });
      if (lifecycle_stopping_ && lifecycle_tasks_.empty()) {
        return;
      }
      task = std::move(lifecycle_tasks_.front());
      lifecycle_tasks_.pop_front();
    }
    task();
  }
}

void VideoOutputManager::Create(
    int64_t handle,
    VideoOutputConfiguration configuration,
    std::function<void(int64_t, int64_t, int64_t)> texture_update_callback,
    FrameRenderedCallback frame_rendered_callback) {
  std::shared_ptr<Slot> previous;
  std::shared_ptr<Slot> slot;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    auto existing = video_outputs_.find(handle);
    if (existing != video_outputs_.end()) {
      previous = existing->second;
      previous->disposed.store(true);
      video_outputs_.erase(existing);
      EnqueueLifecycleTask([previous]() { previous->output.reset(); });
    }
    slot = std::make_shared<Slot>();
    slot->frame_callback = frame_rendered_callback;
    video_outputs_.insert(std::make_pair(handle, slot));
  }
  EnqueueLifecycleTask(
      [this, handle, configuration, slot,
       texture_update_callback = std::move(texture_update_callback)]() {
        {
          std::lock_guard<std::mutex> lock(mutex_);
          if (slot->disposed.load()) {
            return;
          }
          auto it = video_outputs_.find(handle);
          if (it == video_outputs_.end() || it->second != slot) {
            return;
          }
        }
        auto instance = std::make_unique<VideoOutput>(
            handle, configuration, registrar_, thread_pool_.get());
        instance->SetTextureUpdateCallback(texture_update_callback);
        std::weak_ptr<Slot> weak_slot = slot;
        instance->SetFrameRenderedCallback(
            [weak_slot, handle](int64_t texture_id, bool resized) {
              auto slot = weak_slot.lock();
              if (slot == nullptr || slot->disposed.load()) {
                return;
              }
              if (slot->frame_callback) {
                slot->frame_callback(texture_id, resized);
              }
            });
        {
          std::lock_guard<std::mutex> lock(mutex_);
          if (slot->disposed.load()) {
            instance.reset();
            return;
          }
          slot->output = std::move(instance);
        }
        // Enable after storing so a callback raised during enable cannot
        // outlive the slot's ownership. Disposal is serialized on this same
        // worker, so slot->output is still alive here.
        auto* output = slot->output.get();
        if (output != nullptr) {
          output->EnableRenderCallbacks();
        }
      });
}

void VideoOutputManager::SetSize(int64_t handle,
                                 std::optional<int64_t> width,
                                 std::optional<int64_t> height) {
  std::shared_ptr<Slot> slot;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = video_outputs_.find(handle);
    if (it == video_outputs_.end() || it->second == nullptr) {
      return;
    }
    slot = it->second;
  }
  // Serialize with Create/Dispose on the lifecycle worker so a resize request
  // arriving while the output is still being constructed is applied to that
  // output instead of being dropped, while never touching a disposed slot.
  EnqueueLifecycleTask([this, handle, slot, width, height]() {
    std::lock_guard<std::mutex> lock(mutex_);
    if (slot->disposed.load()) {
      return;
    }
    auto it = video_outputs_.find(handle);
    if (it == video_outputs_.end() || it->second != slot) {
      return;
    }
    if (slot->output != nullptr) {
      slot->output->SetSize(width, height);
    }
  });
}

void VideoOutputManager::RequestResize(int64_t handle) {
  std::shared_ptr<Slot> slot;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = video_outputs_.find(handle);
    if (it == video_outputs_.end() || it->second == nullptr) {
      return;
    }
    slot = it->second;
  }
  EnqueueLifecycleTask([this, handle, slot]() {
    std::lock_guard<std::mutex> lock(mutex_);
    if (slot->disposed.load()) {
      return;
    }
    auto it = video_outputs_.find(handle);
    if (it == video_outputs_.end() || it->second != slot) {
      return;
    }
    if (slot->output != nullptr) {
      slot->output->RequestResize();
    }
  });
}

void VideoOutputManager::Dispose(int64_t handle) {
  std::shared_ptr<Slot> slot;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = video_outputs_.find(handle);
    if (it == video_outputs_.end()) {
      return;
    }
    slot = it->second;
    if (slot != nullptr) {
      slot->disposed.store(true);
    }
    video_outputs_.erase(it);
  }
  if (slot != nullptr) {
    EnqueueLifecycleTask([slot]() { slot->output.reset(); });
  }
}

VideoOutputManager::~VideoOutputManager() {
  std::vector<std::shared_ptr<Slot>> slots;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    for (auto& entry : video_outputs_) {
      if (entry.second != nullptr) {
        entry.second->disposed.store(true);
        slots.push_back(entry.second);
      }
    }
    video_outputs_.clear();
  }
  for (auto& slot : slots) {
    EnqueueLifecycleTask([slot]() { slot->output.reset(); });
  }
  {
    std::lock_guard<std::mutex> lock(lifecycle_mutex_);
    lifecycle_stopping_ = true;
  }
  lifecycle_condition_.notify_all();
  if (lifecycle_thread_.joinable()) {
    lifecycle_thread_.join();
  }
}
