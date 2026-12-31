set(core ${CMAKE_CURRENT_LIST_DIR}/../core)
set(parts app history json network packets pages plugin script text typing updates web web_address wifi_setup zones)
list(TRANSFORM parts PREPEND ${core}/)
list(TRANSFORM parts APPEND .cpp)
set(built_in ${CMAKE_CURRENT_BINARY_DIR}/built_in.cpp)

set(srcs main.cpp machine.cpp platform.cpp server.cpp update.cpp ${parts} ${built_in})
if(CONFIG_SOFTKEY_PRETEND_PAD)
    list(APPEND srcs pad_pretend.cpp)
else()
    list(APPEND srcs pad_usb.cpp)
endif()

if(CONFIG_SOFTKEY_BLUETOOTH OR CONFIG_SOFTKEY_PRETEND_BLUETOOTH)
    list(APPEND srcs bluetooth.cpp)
endif()

idf_component_register(SRCS ${srcs} INCLUDE_DIRS ${core} EMBED_FILES ${core}/font.bin
    PRIV_REQUIRES monocypher qrcodegen quickjs littlefs usb esp_wifi esp_eth esp_netif esp_event nvs_flash esp_http_server esp_http_client esp-tls
                  app_update esp_app_format esp_psram esp_timer mbedtls lwip esp_driver_gpio esp_driver_spi esp_driver_uart esp_driver_usb_serial_jtag esp_driver_tsens esp_rom bootloader_support
                  protocomm wifi_provisioning)
idf_component_get_property(provisioning wifi_provisioning COMPONENT_DIR)
target_include_directories(${COMPONENT_LIB} PRIVATE ${provisioning}/src)      # for wifi_ctrl.h, which has no public one
target_compile_options(${COMPONENT_LIB} PRIVATE -Wno-missing-field-initializers -Wno-maybe-uninitialized
    -fno-merge-constants)       # see ZONES in zones.cpp

file(GLOB inside ${CMAKE_CURRENT_LIST_DIR}/../web/* ${CMAKE_CURRENT_LIST_DIR}/../plugins/*/* ${CMAKE_CURRENT_LIST_DIR}/../../plugins/optional/home-assistant/plugin.*)
add_custom_command(OUTPUT ${built_in} COMMAND ${PYTHON} ${CMAKE_CURRENT_LIST_DIR}/../tools/embed.py ${built_in}
    DEPENDS ${inside} ${CMAKE_CURRENT_LIST_DIR}/../tools/embed.py)
