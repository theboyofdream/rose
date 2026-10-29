CXX := clang++
CC := clang
TARGET := --target=x86_64-w64-windows-gnu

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

all: rose.exe

miniz.o: vendor/include/miniz/miniz.c
	$(CC) $(CFLAGS) -c $< -o $@

rose.exe: $(SRCS) miniz.o
	$(CXX) $(CXXFLAGS) $(SRCS) miniz.o $(LDFLAGS) -o $@

test: test_runner.exe
	@./test_runner.exe

test_runner.exe: $(TEST_SRCS) miniz.o
	$(CXX) $(CXXFLAGS) $(TEST_SRCS) miniz.o $(LDFLAGS) -o $@

.PHONY: all test clean

clean:
	rm -f rose.exe test_runner.exe miniz.o

