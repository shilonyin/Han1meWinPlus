# 单引擎播放窗口关闭后，插件静态合成器不能等到 DLL 卸载才释放。
# 只编译构建目录中的副本，避免改写用户共用的 Pub 缓存。
function(release_webview_compositor target)
  get_target_property(root ${target} SOURCE_DIR)
  get_target_property(sources ${target} SOURCES)
  set(manager "in_app_webview/in_app_webview_manager.cpp")
  if(NOT manager IN_LIST sources)
    message(WARNING "WebView manager source changed. Check window shutdown.")
    return()
  endif()
  set(original "${root}/${manager}")
  set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${original}")
  file(READ "${original}" source)
  set(anchor "windowWebViews.clear();")
  if(NOT source MATCHES "InAppWebViewManager::~InAppWebViewManager" OR
     NOT source MATCHES "windowWebViews[.]clear[(][)];")
    message(WARNING "Check WebView manager cleanup after the plugin upgrade.")
    return()
  endif()
  string(REPLACE "${anchor}" "${anchor}
    compositor_ = nullptr;
    graphics_context_.reset();
    dispatcher_queue_controller_ = nullptr;
    rohelper_.reset();
    valid_ = false;" source "${source}")
  set(patched "${CMAKE_CURRENT_BINARY_DIR}/in_app_webview_manager.cpp")
  file(GENERATE OUTPUT "${patched}" CONTENT "${source}")
  list(REMOVE_ITEM sources "${manager}")
  set_property(TARGET ${target} PROPERTY SOURCES "${sources};${patched}")
  target_include_directories(${target} PRIVATE "${root}/in_app_webview")
endfunction()

release_webview_compositor(flutter_inappwebview_windows_plugin)
