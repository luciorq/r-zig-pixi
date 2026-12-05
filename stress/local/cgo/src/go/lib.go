// Built by ../Makevars as a C archive (go build -buildmode=c-archive):
// three exported functions, the second of which starts goroutines that
// talk through a channel, so the Go runtime's threads run inside R.
package main

import "C"

import "runtime"

//export GoAdd
func GoAdd(a, b C.int) C.int { return a + b }

//export GoSum
func GoSum(n C.int) C.longlong {
	parts := make(chan int64)
	const workers = 4
	for w := 0; w < workers; w++ {
		go func(w int) {
			var s int64
			for i := w + 1; i <= int(n); i += workers {
				s += int64(i)
			}
			parts <- s
		}(w)
	}
	var total int64
	for w := 0; w < workers; w++ {
		total += <-parts
	}
	return C.longlong(total)
}

// GoVersion's string is the caller's to free (C.free).
//
//export GoVersion
func GoVersion() *C.char { return C.CString(runtime.Version()) }

func main() {}
