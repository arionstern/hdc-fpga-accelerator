ifeq ($(origin CXX),default)
CXX := aarch64-linux-gnu-g++
endif
CPPFLAGS ?=
CXXFLAGS ?= -O2 -g
CXXSTD ?= -std=c++17
WARNFLAGS ?= -Wall -Wextra -Wpedantic

TARGET := hdc_fpga
BUILD_DIR := build
SOURCES := main.cpp Board.cpp Timer.cpp
OBJECTS := $(SOURCES:%.cpp=$(BUILD_DIR)/%.o)
DEPS := $(OBJECTS:.o=.d)

.PHONY: all clean
all: $(TARGET)

$(TARGET): $(OBJECTS)
	$(CXX) $(CXXSTD) $(CXXFLAGS) $(LDFLAGS) $^ $(LDLIBS) -o $@

$(BUILD_DIR)/%.o: %.cpp
	@mkdir -p $(dir $@)
	$(CXX) $(CPPFLAGS) $(CXXSTD) $(WARNFLAGS) $(CXXFLAGS) -MMD -MP -c $< -o $@

clean:
	$(RM) -r $(BUILD_DIR) $(TARGET)

-include $(DEPS)
