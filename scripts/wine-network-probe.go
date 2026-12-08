// Read-only Windows networking probe. Build with:
// CGO_ENABLED=0 GOOS=windows GOARCH=amd64 go build -trimpath -o wine-network-probe.exe wine-network-probe.go
// No Strada dependency, credentials or TLS material. Runs under the existing Wine prefix.
package main

import (
	"context"
	"fmt"
	"net"
	"syscall"
	"time"
	"unsafe"
)

const (
	bufferOverflow = 111
)

func main() {
	gaa := syscall.NewLazyDLL("iphlpapi.dll").NewProc("GetAdaptersAddresses")
	if err := gaa.Find(); err != nil {
		fmt.Printf("GetAdaptersAddresses unavailable: %v\n", err)
		return
	}
	fmt.Println("GetAdaptersAddresses (Win32 return codes; 0=success, 13=invalid data)")
	for _, f := range []struct {
		name  string
		value uintptr
	}{{"UNSPEC", 0}, {"IPv4", 2}, {"IPv6", 23}} {
		for _, fl := range []struct {
			name  string
			value uintptr
		}{
			{"default", 0}, {"skip DNS", 0x8}, {"prefix", 0x10},
			{"gateways", 0x80}, {"prefix+gateways", 0x90}, {"prefix+gateways, skip DNS", 0x98},
			{"prefix+gateways+wins", 0xd0}, {"all interfaces+prefix+gateways", 0x190},
		} {
			// Microsoft recommends an initial 15 KB buffer. Retry only if the API requests it.
			n := uint32(15 * 1024)
			ret := uintptr(bufferOverflow)
			for i := 0; i < 3; i++ {
				if n == 0 || n > 16*1024*1024 {
					break
				}
				buf := make([]byte, n)
				ret, _, _ = gaa.Call(f.value, fl.value, 0, uintptr(unsafe.Pointer(&buf[0])), uintptr(unsafe.Pointer(&n)))
				if ret != bufferOverflow {
					break
				}
			}
			fmt.Printf("%-6s flags=0x%03x %-31s code=%d (%d bytes)\n", f.name, fl.value, fl.name, ret, n)
		}
	}
	if interfaces, err := net.Interfaces(); err != nil {
		fmt.Printf("Go net.Interfaces: ERROR: %v\n", err)
	} else {
		fmt.Printf("Go net.Interfaces: OK (%d interfaces)\n", len(interfaces))
	}
	ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
	defer cancel()
	if ips, err := net.DefaultResolver.LookupHost(ctx, "time.strada.tech"); err != nil {
		fmt.Printf("Windows resolver lookup: ERROR: %v\n", err)
	} else {
		fmt.Printf("Windows resolver lookup: OK (%d addresses)\n", len(ips))
	}
}
