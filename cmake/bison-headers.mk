# Bison's all target prepares these gnulib headers before compiling the CLI.
.PHONY: bison-headers
bison-headers: $(filter lib/%,$(BUILT_SOURCES))
