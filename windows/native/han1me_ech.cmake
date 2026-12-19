# 原生 Windows TLS 1.3 ECH 动态库（han1me_ech.dll）自动构建与安装规则。
# 使用 rustls 0.23 + aws-lc-rs 在本地完成真 ECH 握手；若本机未安装 cargo 则优雅跳过，
# Dart 侧会自动降级回标准 TLS 直连，不阻断普通开发机构建。
set(HAN1ME_ECH_DIR "${CMAKE_CURRENT_SOURCE_DIR}/native/han1me_ech")
set(HAN1ME_ECH_MANIFEST "${HAN1ME_ECH_DIR}/Cargo.toml")
set(HAN1ME_ECH_TARGET_DIR "${HAN1ME_ECH_DIR}/target")
set(HAN1ME_ECH_DLL "${HAN1ME_ECH_TARGET_DIR}/release/han1me_ech.dll")

find_program(
  HAN1ME_ECH_CARGO
  NAMES cargo cargo.exe
  HINTS "$ENV{CARGO_HOME}/bin" "$ENV{USERPROFILE}/.cargo/bin"
)

if(HAN1ME_ECH_CARGO AND EXISTS "${HAN1ME_ECH_MANIFEST}")
  add_custom_target(
    han1me_ech_native ALL
    COMMAND "${CMAKE_COMMAND}" -E env "CMAKE=${CMAKE_COMMAND}"
      "${HAN1ME_ECH_CARGO}" build --release
      --manifest-path "${HAN1ME_ECH_MANIFEST}"
      --target-dir "${HAN1ME_ECH_TARGET_DIR}"
    WORKING_DIRECTORY "${HAN1ME_ECH_DIR}"
    COMMENT "Building native Windows TLS 1.3 ECH library (han1me_ech.dll)"
    VERBATIM
  )
  add_dependencies(${BINARY_NAME} han1me_ech_native)
  set(HAN1ME_ECH_BUNDLED_DLL "${HAN1ME_ECH_DLL}")
elseif(EXISTS "${HAN1ME_ECH_DLL}")
  set(HAN1ME_ECH_BUNDLED_DLL "${HAN1ME_ECH_DLL}")
  message(STATUS "Using prebuilt han1me_ech.dll at ${HAN1ME_ECH_DLL}")
else()
  message(STATUS "cargo not found; skipping optional han1me_ech.dll build")
endif()
