# Paylaş penceresinin programı; bkz. main.cpp. Flutter kullanmaz. C++/WinRT,
# runner'ın standart ayarlarının kapattığı istisnaları ister.
add_executable(lft_share WIN32
  "main.cpp"
  "../runner/shell.cpp"
)
target_compile_features(lft_share PRIVATE cxx_std_17)
target_compile_options(lft_share PRIVATE /W4 /WX /EHsc /utf-8)
target_compile_definitions(lft_share PRIVATE NOMINMAX UNICODE _UNICODE)
target_link_libraries(lft_share PRIVATE windowsapp.lib shell32.lib user32.lib advapi32.lib)
