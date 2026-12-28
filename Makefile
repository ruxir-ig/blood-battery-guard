BLOOD ?= blood
BIN := blood-battery-guard
SOURCES := package.blood $(wildcard src/*.blood)

.PHONY: build test clean

build: $(BIN)

$(BIN): $(SOURCES)
	$(BLOOD) build --release -o ./$(BIN)

test: build
	$(BLOOD) test
	sh tests/blackbox.sh ./$(BIN)

clean:
	rm -f $(BIN)
