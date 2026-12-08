// Windows-only probe for the GStreamer runtime supplied with Strada.
package main

import (
	"fmt"
	"os"
	"syscall"
	"unsafe"
)

func main() {
	gst, err := syscall.LoadDLL("gstreamer-full-1.0.dll")
	if err != nil {
		fmt.Println(err)
		os.Exit(1)
	}
	init := gst.MustFindProc("gst_init_check")
	version := gst.MustFindProc("gst_version")
	find := gst.MustFindProc("gst_element_factory_find")
	parse := gst.MustFindProc("gst_parse_launch")
	setState := gst.MustFindProc("gst_element_set_state")
	getBus := gst.MustFindProc("gst_element_get_bus")
	pop := gst.MustFindProc("gst_bus_timed_pop_filtered")
	unref := gst.MustFindProc("gst_object_unref")
	unrefMessage := gst.MustFindProc("gst_mini_object_unref")

	ok, _, _ := init.Call(0, 0, 0)
	if ok == 0 {
		fmt.Println("GStreamer initialization failed")
		os.Exit(1)
	}
	var major, minor, micro, nano uint32
	version.Call(uintptr(unsafe.Pointer(&major)), uintptr(unsafe.Pointer(&minor)), uintptr(unsafe.Pointer(&micro)), uintptr(unsafe.Pointer(&nano)))
	fmt.Printf("Bundled GStreamer %d.%d.%d (nano %d)\n", major, minor, micro, nano)
	for _, name := range []string{"nvh265enc", "nvautogpuh265enc", "nvd3d11h265enc", "nvh264enc", "mfh265enc", "x265enc", "videotestsrc", "fakesink"} {
		cName, _ := syscall.BytePtrFromString(name)
		factory, _, _ := find.Call(uintptr(unsafe.Pointer(cName)))
		fmt.Printf("%s available: %t\n", name, factory != 0)
		if factory != 0 {
			unref.Call(factory)
		}
	}
	cDescription, _ := syscall.BytePtrFromString("videotestsrc num-buffers=90 ! video/x-raw,format=NV12,width=1280,height=720,framerate=30/1 ! nvh265enc ! h265parse ! video/x-h265,stream-format=byte-stream ! filesink location=nvenc-probe.h265")
	var gerror uintptr
	pipeline, _, _ := parse.Call(uintptr(unsafe.Pointer(cDescription)), uintptr(unsafe.Pointer(&gerror)))
	if pipeline == 0 || gerror != 0 {
		if pipeline != 0 {
			unref.Call(pipeline)
		}
		fmt.Println("Could not assemble NVENC H.265 pipeline")
		os.Exit(2)
	}

	bus, _, _ := getBus.Call(pipeline)
	state, _, _ := setState.Call(pipeline, 4)
	message, _, _ := pop.Call(bus, 10_000_000_000, 1)
	setState.Call(pipeline, 1)
	unref.Call(bus)
	unref.Call(pipeline)
	if message != 0 {
		unrefMessage.Call(message)
	}
	fmt.Printf("NVENC H.265 pipeline state %d, EOS reached: %t\n", state, message != 0)
	if message == 0 {
		os.Exit(3)
	}
}
