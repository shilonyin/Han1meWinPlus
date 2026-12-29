# media_kit_video 2.0.1 在切源时先公布新 ID 再插入描述符，旧回调可能查到空表。
# 只改构建目录副本。升级插件后若锚点变化，必须重新确认上游是否已修复。
function(protect_video_textures target)
  get_target_property(root ${target} SOURCE_DIR)
  get_target_property(sources ${target} SOURCES)
  if(NOT "video_output.cc" IN_LIST sources)
    message(FATAL_ERROR "Review media_kit_video Windows texture registration after plugin changes.")
  endif()
  set(original "${root}/video_output.cc")
  set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${original}")
  file(READ "${original}" source)

  # 注册和注销都可能回调 Flutter，锁只覆盖本地 ID 与描述符表的变更。
  string(REPLACE "    texture_id_ = 0;" [=[    std::lock_guard<std::mutex> clear_lock(textures_mutex_);
    texture_id_ = 0;]=] source "${source}")
  string(REPLACE "    texture_id_ =\n        registrar_->texture_registrar()->RegisterTexture"
                 "    const auto registered_id =\n        registrar_->texture_registrar()->RegisterTexture"
                 source "${source}")
  string(REPLACE [=[    std::cout << "media_kit: VideoOutput: Create Texture: " << texture_id_
              << std::endl;
    std::lock_guard<std::mutex> lock(textures_mutex_);]=]
                 [=[    std::lock_guard<std::mutex> lock(textures_mutex_);
    texture_id_ = registered_id;]=] source "${source}")

  # 回调只允许返回注册时绑定的描述符。表项已移除、切换中或代际不符都跳过该帧。
  string(REPLACE [=[kFlutterDesktopGpuSurfaceTypeDxgiSharedHandle, [&](auto, auto) {
              std::lock_guard<std::mutex> lock(textures_mutex_);
              if (texture_id_) {
                surface_manager_->Read();
                return textures_.at(texture_id_).get();]=]
                 [=[kFlutterDesktopGpuSurfaceTypeDxgiSharedHandle, [this, expected = texture.get()](auto, auto) {
              std::lock_guard<std::mutex> lock(textures_mutex_);
              const auto it = textures_.find(texture_id_);
              if (it != textures_.end() && it->second.get() == expected) {
                surface_manager_->Read();
                return it->second.get();]=] source "${source}")
  string(REPLACE [=[flutter::PixelBufferTexture([&](auto, auto) {
          std::lock_guard<std::mutex> lock(textures_mutex_);
          if (texture_id_) {
            return pixel_buffer_textures_.at(texture_id_).get();]=]
                 [=[flutter::PixelBufferTexture([this, expected = pixel_buffer_texture.get()](auto, auto) {
          std::lock_guard<std::mutex> lock(textures_mutex_);
          const auto it = pixel_buffer_textures_.find(texture_id_);
          if (it != pixel_buffer_textures_.end() && it->second.get() == expected) {
            return it->second.get();]=] source "${source}")

  foreach(anchor "const auto registered_id =" "texture_id_ = registered_id" "get[(][)] == expected")
    string(REGEX MATCHALL "${anchor}" matches "${source}")
    list(LENGTH matches count)
    if(NOT count EQUAL 2 OR NOT source MATCHES "clear_lock")
      message(FATAL_ERROR "Review media_kit_video texture guards: ${anchor}")
    endif()
  endforeach()
  set(patched "${CMAKE_CURRENT_BINARY_DIR}/video_output.cc")
  file(WRITE "${patched}.in" "${source}")
  configure_file("${patched}.in" "${patched}" COPYONLY)
  list(REMOVE_ITEM sources "video_output.cc")
  set_property(TARGET ${target} PROPERTY SOURCES "${sources};${patched}")
  target_include_directories(${target} PRIVATE "${root}")
endfunction()

protect_video_textures(media_kit_video_plugin)
