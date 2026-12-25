.DEFAULT_GOAL := all
.PHONY: all
all: js.awk
SOURCES := src/main.awk src/io.awk src/services.awk src/value.awk src/number.awk src/bigint.awk src/object.awk \
           src/lex.awk src/parse.awk src/moduleparse.awk src/compile.awk \
           src/vm.awk src/module.awk src/builtins.awk \
           src/statement.awk src/class.awk src/iteration.awk \
           src/promise.awk src/sequence.awk src/library.awk src/collection.awk \
           src/regexp.awk src/buffer.awk src/date.awk src/temporal.awk src/gc.awk src/disposal.awk \
           src/unicode.awk src/data_ucd.awk src/timezone.awk src/data_tz.awk

js.awk: $(SOURCES) LICENSE Makefile
	@awk '{print}' $(SOURCES) > $@.tmp
	@awk 'BEGIN { print "" } { print "# " $$0 }' LICENSE >> $@.tmp
	@mv $@.tmp $@

.PHONY: suite
suite:
	/usr/bin/python3 -B tools/suite.py
