CXX := clang++
CC := clang
TARGET := --target=x86_64-w64-windows-gnu

CXXFLAGS = $(TARGET) -std=c++17 -Wall -Wextra -O2 -Isrc -Ivendor/ftxui/include -Ivendor/include -Ivendor/curl/include
CFLAGS = $(TARGET) -O2 -Ivendor/include
LDFLAGS := -Lvendor/ftxui/lib -Lvendor/curl/lib -lftxui-component -lftxui-dom -lftxui-screen -lpthread -lcurl -lbcrypt

SRCS = src/main.cpp \
       src/common/paths.cpp \
       src/common/config.cpp \
       src/common/checksum.cpp \
       src/common/net.cpp \
       src/common/fs.cpp \
       src/common/errors.cpp \
       src/intl/intl.cpp \
       src/runtimes/model.cpp \
       src/runtimes/spec.cpp \
       src/runtimes/index_cache.cpp \
       src/commands/commands.cpp \
       src/commands/ui.cpp

LIB_SRCS = src/common/paths.cpp \
           src/common/config.cpp \
           src/common/checksum.cpp \
           src/common/net.cpp \
           src/common/fs.cpp \
           src/common/errors.cpp \
           src/intl/intl.cpp \
           src/runtimes/model.cpp \
           src/runtimes/spec.cpp \
           src/runtimes/index_cache.cpp \
           src/commands/commands.cpp \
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

.PHONY: all test
