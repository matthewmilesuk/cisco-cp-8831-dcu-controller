# Builds the parts that also run on an ordinary computer. QUICKJS is where fetch.sh put it.
HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
OUT := $(HERE)../build-host
MONO := $(HERE)../components/monocypher/src/src
QR := $(HERE)../components/qrcodegen/src/c
QUICKJS ?= $(HERE)../components/quickjs/src
CXXFLAGS := -std=c++20 -Wall -Wextra -g -O1 $(EXTRA) -I$(HERE)../core -isystem $(QUICKJS) -isystem $(MONO) -isystem $(QR) -isystem $(MONO)/optional
CORE := app history json network packets pages plugin script text typing updates web web_address wifi_setup zones
ENGINE := quickjs libregexp libunicode cutils xsum
OBJECTS := $(CORE:%=$(OUT)/%.o) $(OUT)/qrcodegen.o $(OUT)/monocypher.o $(OUT)/monocypher-ed25519.o $(ENGINE:%=$(OUT)/%.o) $(OUT)/built_in.o $(OUT)/font.o $(OUT)/host.o

all: $(OUT)/pages $(OUT)/core $(OUT)/softkey-host

$(OUT)/pages: $(OUT)/pages-test.o $(OUT)/qrcodegen.o $(OUT)/pages.o $(OUT)/json.o $(OUT)/text.o $(OUT)/font.o
	$(CXX) $(EXTRA) $^ -o $@
$(OUT)/core: $(OUT)/core-test.o $(filter-out $(OUT)/host.o,$(OBJECTS)) $(OUT)/host-library.o
	$(CXX) $(EXTRA) $^ -o $@ -lcrypto -lz -lpthread -lm
$(OUT)/softkey-host: $(OBJECTS)
	$(CXX) $(EXTRA) $^ -o $@ -lcrypto -lz -lpthread -lm

$(OUT)/%-test.o: $(HERE)%.cpp $(wildcard $(HERE)../core/*.h) | $(OUT)
	$(CXX) $(CXXFLAGS) -c $< -o $@
$(OUT)/host.o: $(HERE)host.cpp $(wildcard $(HERE)../core/*.h) | $(OUT)
	$(CXX) $(CXXFLAGS) -c $< -o $@
$(OUT)/host-library.o: $(HERE)host.cpp $(wildcard $(HERE)../core/*.h) | $(OUT)
	$(CXX) $(CXXFLAGS) -Dmain=unused_main -c $< -o $@
$(ENGINE:%=$(OUT)/%.o): $(OUT)/%.o: $(QUICKJS)/%.c | $(OUT)
	$(CC) -w -O2 -g -D_GNU_SOURCE $(EXTRA) -c $< -o $@
$(OUT)/qrcodegen.o: $(QR)/qrcodegen.c | $(OUT)
	$(CC) -O2 $(EXTRA) -c $< -o $@
$(OUT)/monocypher.o: $(MONO)/monocypher.c | $(OUT)
	$(CC) -O2 $(EXTRA) -c $< -o $@
$(OUT)/monocypher-ed25519.o: $(MONO)/optional/monocypher-ed25519.c | $(OUT)
	$(CC) -O2 $(EXTRA) -I$(MONO) -c $< -o $@
$(OUT)/built_in.cpp: $(HERE)../tools/embed.py $(wildcard $(HERE)../web/* $(HERE)../plugins/*/* $(HERE)../../plugins/optional/home-assistant/*) | $(OUT)
	python3 $< $@
$(OUT)/built_in.o: $(OUT)/built_in.cpp $(wildcard $(HERE)../core/*.h)
	$(CXX) $(CXXFLAGS) -c $< -o $@
$(OUT)/font.o: $(HERE)../core/font.bin | $(OUT)
	cd $(HERE)../core && ld -r -b binary -z noexecstack -o $@ font.bin
$(OUT)/%.o: $(HERE)../core/%.cpp $(wildcard $(HERE)../core/*.h $(HERE)../core/*.inc) | $(OUT)
	$(CXX) $(CXXFLAGS) -c $< -o $@
$(OUT):
	mkdir -p $@
.PHONY: all
