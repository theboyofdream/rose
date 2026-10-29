CXX := clang++
CC := clang
TARGET := --target=x86_64-w64-windows-gnu

CXXFLAGS = $(TARGET) -std=c++17 -Wall -Wextra -O2 -Isrc -Ivendor/ftxui/include -Ivendor/include
CFLAGS = $(TARGET) -O2 -Ivendor/include
LDFLAGS := -Lvendor/ftxui/lib -lftxui-component -lftxui-dom -lftxui-screen -lpthread -lwinhttp -lbcrypt

SRCS = src/main.cpp \
       src/common/paths.cpp \
       src/common/config.cpp \
       src/common/errors.cpp \
       src/intl/intl.cpp \
       src/runtimes/model.cpp \
       src/commands/commands.cpp \
       src/commands/ui.cpp

LIB_SRCS = src/common/paths.cpp \
           src/common/config.cpp \
           src/common/errors.cpp \
           src/intl/intl.cpp \
           src/runtimes/model.cpp \
           src/commands/commands.cpp \
           src/commands/ui.cpp

TEST_SRCS = tests/test_core.cpp $(LIB_SRCS)

all: rose.exe

rose.exe: $(SRCS)
	$(CXX) $(CXXFLAGS) $(SRCS) $(LDFLAGS) -o $@

test: test_runner.exe
	@./test_runner.exe

test_runner.exe: $(TEST_SRCS)
	$(CXX) $(CXXFLAGS) $(TEST_SRCS) $(LDFLAGS) -o $@

.PHONY: all test
