CXX := clang++
CC := clang
TARGET := --target=x86_64-w64-windows-gnu

BUILD_DIR := build
DIST_DIR := dist

ifeq ($(NO_TUI), 1)
    TUI_FLAGS := -DROSE_NO_TUI
    TUI_LIBS :=
else
    TUI_FLAGS := -Ivendor/ftxui/include
    TUI_LIBS := -Lvendor/ftxui/lib -lftxui-component -lftxui-dom -lftxui-screen
endif

CXXFLAGS = $(TARGET) -std=c++17 -Wall -Wextra -O2 -Isrc -Ivendor/include -Ivendor/curl/include $(TUI_FLAGS)
CFLAGS = $(TARGET) -O2 -Ivendor/include
LDFLAGS := -Lvendor/curl/lib $(TUI_LIBS) -lpthread -lcurl -lbcrypt

SRCS = src/main.cpp \
       src/common/context.cpp \
       src/common/paths.cpp \
       src/common/config.cpp \
       src/common/checksum.cpp \
       src/common/net.cpp \
       src/common/fs.cpp \
       src/common/process.cpp \
       src/common/errors.cpp \
       src/intl/intl.cpp \
       src/runtimes/model.cpp \
       src/runtimes/spec.cpp \
       src/runtimes/index_cache.cpp \
       src/runtimes/install.cpp \
       src/runtimes/selection.cpp \
       src/commands/commands.cpp \
       src/commands/pin.cpp \
       src/commands/ui.cpp

LIB_SRCS = src/common/context.cpp \
           src/common/paths.cpp \
           src/common/config.cpp \
           src/common/checksum.cpp \
           src/common/net.cpp \
           src/common/fs.cpp \
           src/common/process.cpp \
           src/common/errors.cpp \
           src/intl/intl.cpp \
           src/runtimes/model.cpp \
           src/runtimes/spec.cpp \
           src/runtimes/index_cache.cpp \
           src/runtimes/install.cpp \
           src/runtimes/selection.cpp \
           src/commands/commands.cpp \
           src/commands/pin.cpp \
           src/commands/ui.cpp

TEST_SRCS = tests/test_core.cpp $(LIB_SRCS)

all: $(DIST_DIR)/rose.exe

$(BUILD_DIR):
	@if not exist $(BUILD_DIR) mkdir $(BUILD_DIR)

$(DIST_DIR):
	@if not exist $(DIST_DIR) mkdir $(DIST_DIR)

$(BUILD_DIR)/miniz.o: vendor/include/miniz/miniz.c | $(BUILD_DIR)
	$(CC) $(CFLAGS) -c $< -o $@

$(DIST_DIR)/rose.exe: $(SRCS) $(BUILD_DIR)/miniz.o | $(DIST_DIR)
	$(CXX) $(CXXFLAGS) $(SRCS) $(BUILD_DIR)/miniz.o $(LDFLAGS) -o $@
	@copy /y vendor\curl\bin\*.dll $(DIST_DIR)\ >nul 2>&1 || true

test: $(BUILD_DIR)/test_runner.exe
	@copy /y vendor\curl\bin\*.dll $(BUILD_DIR)\ >nul 2>&1 || true
	@.\$(BUILD_DIR)\test_runner.exe

$(BUILD_DIR)/test_runner.exe: $(TEST_SRCS) $(BUILD_DIR)/miniz.o | $(BUILD_DIR)
	$(CXX) $(CXXFLAGS) $(TEST_SRCS) $(BUILD_DIR)/miniz.o $(LDFLAGS) -o $@

clean:
	@if exist $(BUILD_DIR) rmdir /s /q $(BUILD_DIR)
	@if exist $(DIST_DIR) rmdir /s /q $(DIST_DIR)
	@if exist miniz.o del /f /q miniz.o
	@if exist rose.exe del /f /q rose.exe
	@if exist test_runner.exe del /f /q test_runner.exe

.PHONY: all test clean
