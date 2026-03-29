CC_ARM32 ?= arm-linux-gnueabihf-gcc
CFLAGS = -static -O2 -Wall -Wextra
SRC = src/touch_filter.c
OUT = touch_filter

all: $(OUT)

$(OUT): $(SRC)
	$(CC_ARM32) $(CFLAGS) -o $@ $<

clean:
	rm -f $(OUT)

.PHONY: all clean
