package main

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"
)

const iPhoneUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

func testTracker(now *time.Time) (*tracker, *sync.WaitGroup) {
	var wg sync.WaitGroup
	tr := newTracker()
	tr.now = func() time.Time { return *now }
	tr.self = func(ip string) bool { return ip == "127.0.0.1" }
	tr.lookup = func(ip string) (string, string) {
		defer wg.Done()
		return "phone.local", "3a:12:00:aa:bb:cc"
	}
	return tr, &wg
}

func request(tr *tracker, method, path, ip, ua string) {
	r := httptest.NewRequest(method, path, nil)
	r.RemoteAddr = ip + ":51234"
	r.Header.Set("User-Agent", ua)
	tr.wrap(http.NotFoundHandler()).ServeHTTP(httptest.NewRecorder(), r)
}

func TestTrackerListsDevices(t *testing.T) {
	now := time.Date(2026, 12, 13, 12, 0, 0, 0, time.UTC)
	tr, wg := testTracker(&now)
	wg.Add(1)
	request(tr, "GET", "/", "192.168.1.20", iPhoneUA)
	now = now.Add(time.Second)
	request(tr, "GET", "/text", "127.0.0.1", "Mozilla/5.0 (Macintosh) AppleWebKit/605.1.15")
	wg.Wait() // only the phone is looked up; this Mac isn't

	list := tr.snapshot()
	if len(list) != 2 {
		t.Fatalf("got %d devices", len(list))
	}
	phone, mac := list[0], list[1]
	if phone.IP != "192.168.1.20" || phone.Device != "iPhone · Safari" || phone.Self || !phone.Active ||
		phone.Hostname != "phone.local" || phone.MAC != "3a:12:00:aa:bb:cc" {
		t.Errorf("phone: %+v", phone)
	}
	if !mac.Self || mac.Device != "Mac · WebKit" || mac.Hostname != "" {
		t.Errorf("this Mac: %+v", mac)
	}

	now = now.Add(activeWindow - time.Second)
	if tr.snapshot()[0].Active {
		t.Error("a device quiet for 30s should be inactive")
	}
}

func TestPollingIsNotActivity(t *testing.T) {
	now := time.Date(2026, 12, 13, 12, 0, 0, 0, time.UTC)
	tr, wg := testTracker(&now)
	wg.Add(1)
	request(tr, "GET", "/", "192.168.1.20", iPhoneUA)
	wg.Wait()
	for _, step := range []struct {
		method, path string
		activity     bool
	}{
		{"GET", "/text", false}, {"GET", "/files", false}, {"GET", "/config", false}, {"GET", "/pad.js", false},
		{"POST", "/text", true}, {"POST", "/files", true}, {"GET", "/files/abc", true},
		{"DELETE", "/files/abc", true}, {"GET", "/browse/", true}, {"GET", "/", true},
	} {
		now = now.Add(time.Minute)
		request(tr, step.method, step.path, "192.168.1.20", iPhoneUA)
		if got := tr.idleFor() == 0; got != step.activity {
			t.Errorf("%s %s: activity=%v, want %v", step.method, step.path, got, step.activity)
		}
	}
}

func TestStopReason(t *testing.T) {
	for _, c := range []struct {
		since, idle, max, idleLimit time.Duration
		want                        string
	}{
		{time.Hour, time.Hour, 0, 0, ""},
		{time.Hour, time.Minute, 2 * time.Hour, 30 * time.Minute, ""},
		{2 * time.Hour, time.Minute, 2 * time.Hour, 30 * time.Minute, "time_limit"},
		{time.Hour, 30 * time.Minute, 2 * time.Hour, 30 * time.Minute, "idle"},
		{time.Hour, 29 * time.Minute, 0, 30 * time.Minute, ""},
	} {
		if got := stopReason(c.since, c.idle, c.max, c.idleLimit); got != c.want {
			t.Errorf("%+v: got %q", c, got)
		}
	}
}

func TestDescribeUserAgent(t *testing.T) {
	for ua, want := range map[string]string{
		iPhoneUA: "iPhone · Safari",
		"Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36 Edg/131.0": "Windows · Edge",
		"Mozilla/5.0 (Linux; Android 15) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Mobile Safari/537.36":              "Android · Chrome",
		"Mozilla/5.0 (Macintosh; Intel Mac OS X 10.15; rv:133.0) Gecko/20100101 Firefox/133.0":                                  "Mac · Firefox",
		"curl/8.7.1": "curl",
		"":           "",
	} {
		if got := describeUserAgent(ua); got != want {
			t.Errorf("%q: got %q, want %q", ua, got, want)
		}
	}
}

// Devices that fail the password never show up in the list.
func TestTrackerOnlySeesAuthorizedRequests(t *testing.T) {
	now := time.Now()
	tr, _ := testTracker(&now)
	tr.lookup = func(string) (string, string) { return "", "" }
	p, _ := newPad(t.TempDir() + "/pad.txt")
	h := newHandler(p, nil, nil, "secret", tr, nil, 0)
	r := httptest.NewRequest("GET", "/text", nil)
	r.RemoteAddr = "192.168.1.66:5000"
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, r)
	if rec.Code != 401 || len(tr.snapshot()) != 0 {
		t.Errorf("unauthorized request: code %d, devices %d", rec.Code, len(tr.snapshot()))
	}
	r.SetBasicAuth("", "secret")
	h.ServeHTTP(httptest.NewRecorder(), r)
	if list := tr.snapshot(); len(list) != 1 || !strings.HasPrefix(list[0].IP, "192.168.1.66") {
		t.Errorf("authorized request not listed: %+v", list)
	}
}
