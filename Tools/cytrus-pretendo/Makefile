# Builds and runs the Pretendo Network redirect tests.
#
# The redirect logic is header only and has no emulator dependencies, so it can be tested with any
# C++20 compiler: `make test`

CXX ?= c++
CXXFLAGS ?= -std=c++20 -O2 -Wall -Wextra -Werror

.PHONY: test clean

test: self_test
	./self_test

self_test: self_test.cpp pretendo.h
	$(CXX) $(CXXFLAGS) -o self_test self_test.cpp

clean:
	rm -f self_test
