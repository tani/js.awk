.DEFAULT_GOAL := all
.PHONY: all
all: host js.awk
SOURCES := src/main.awk src/io.awk src/value.awk src/number.awk src/bigint.awk src/object.awk \
           src/lex.awk src/parse.awk src/moduleparse.awk src/compile.awk \
           src/vm.awk src/module.awk src/builtins.awk \
           src/statement.awk src/class.awk src/iteration.awk \
           src/promise.awk src/sequence.awk src/library.awk src/collection.awk \
           src/regexp.awk src/buffer.awk src/date.awk src/temporal.awk src/gc.awk src/disposal.awk

js.awk: $(SOURCES)
	@awk '{print}' $^ > $@.tmp && mv $@.tmp $@

include host/build.mk

.PHONY: suite
suite:
	/usr/bin/python3 -B tools/suite.py
