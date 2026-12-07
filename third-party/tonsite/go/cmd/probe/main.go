package main

import (
	"fmt"
	"os"
	"time"

	"alkugram/tonsite"
)

func main() {
	url := "http://7222.ton/"
	if len(os.Args) > 1 {
		url = os.Args[1]
	}
	t0 := time.Now()
	if err := tonsite.Start(""); err != nil {
		fmt.Println("start:", err)
		os.Exit(1)
	}
	fmt.Println("ready in", time.Since(t0))
	for i := 0; i < 2; i++ {
		t1 := time.Now()
		r, err := tonsite.Fetch("GET", url, "", nil)
		if err != nil {
			fmt.Println("fetch:", err)
			os.Exit(1)
		}
		n := len(r.Body)
		if n > 120 {
			n = 120
		}
		fmt.Println("status", r.Status, "bytes", len(r.Body), "in", time.Since(t1), r.Headers)
		fmt.Println(string(r.Body[:n]))
	}
}
