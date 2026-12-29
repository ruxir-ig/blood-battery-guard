BLOOD ?= blood
BIN := blood-battery-guard
SOURCES := package.blood $(wildcard src/*.blood)

.PHONY: build test clean

build: $(BIN)

# The guard is nearly always idle, so small code (less memory) beats fast code.
$(BIN): $(SOURCES)
	$(BLOOD) build --release --opt s -o ./$(BIN)

test: build
	$(BLOOD) test
	sh tests/blackbox.sh ./$(BIN)

clean:
	rm -f $(BIN)
