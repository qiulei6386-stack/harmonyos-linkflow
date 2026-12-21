package main

import (
	"bytes"
	"fmt"
	"go/scanner"
	"go/token"
	"os"
	"path/filepath"
	"strings"
)

type count struct{ N, L, C int }

func main() {
	groups := []string{"independent", "engine", "tun"}
	base := []string{"core/mini-box", "core/linkflow-singbox/pkg/engine", "core/linkflow-singbox/pkg/minitun"}
	for k, root := range base {
		var a [2]count
		err := filepath.WalkDir(root, func(f string, d os.DirEntry, err error) error {
			if err != nil {
				return err
			}
			if d.IsDir() || !strings.HasSuffix(f, ".go") {
				return nil
			}
			name := d.Name()
			if k == 1 && !strings.HasPrefix(name, "backend_mini") && !strings.HasPrefix(name, "mini_") {
				return nil
			}
			b, e := os.ReadFile(f)
			if e != nil {
				return e
			}
			if bytes.Contains(b, []byte("Code generated ")) && bytes.Contains(b, []byte("DO NOT EDIT.")) {
				return nil
			}
			c := &a[0]
			if strings.HasSuffix(f, "_test.go") {
				c = &a[1]
			}
			c.N++
			c.L += bytes.Count(b, []byte{10})
			if len(b) > 0 && b[len(b)-1] != 10 {
				c.L++
			}
			fs := token.NewFileSet()
			u := fs.AddFile(f, fs.Base(), len(b))
			var s scanner.Scanner
			s.Init(u, b, nil, 0)
			seen := map[int]bool{}
			for {
				p, t, l := s.Scan()
				if t == token.EOF {
					break
				}
				if t == token.SEMICOLON && l == "\n" {
					continue
				}
				n := u.PositionFor(p, false).Line
				seen[n] = true
				if t == token.STRING {
					for i, v := range strings.Split(l, "\n") {
						if strings.TrimSpace(v) != "" {
							seen[n+i] = true
						}
					}
				}
			}
			if s.ErrorCount != 0 {
				panic(f)
			}
			c.C += len(seen)
			return nil
		})
		if err != nil {
			panic(err)
		}
		fmt.Printf("%s: implementation files=%d physical=%d code=%d test files=%d physical=%d code=%d\n", groups[k], a[0].N, a[0].L, a[0].C, a[1].N, a[1].L, a[1].C)
	}
}
