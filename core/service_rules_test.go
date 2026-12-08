package core

import (
	"net/http"
	"testing"
)

func TestNormalizeRegion(t *testing.T) {
	cases := map[string]string{
		"US":    "US",
		"jp":    "JP",
		"CHN":   "CN",
		"usa":   "US",
		"HKG":   "HK",
		"ZZZ":   "",
		"C":     "",
		"CNAAA": "",
		"":      "",
		"1A":    "",
	}
	for input, want := range cases {
		if got := normalizeRegion(input); got != want {
			t.Errorf("normalizeRegion(%q) = %q, want %q", input, got, want)
		}
	}
}

func TestClaudeBlockListIsAlpha2(t *testing.T) {
	for _, code := range claudeBlockedRegions {
		if normalizeRegion(code) != code {
			t.Errorf("claude block list entry %q is not already alpha-2", code)
		}
	}
}

func TestTikTokStatus(t *testing.T) {
	cases := []struct {
		code int
		body string
		want string
	}{
		{http.StatusOK, `{"region":"JP"}`, serviceAvailable},
		{http.StatusForbidden, "", serviceUnsupportedRegion},
		{http.StatusUnavailableForLegalReasons, "", serviceUnsupportedRegion},
		{http.StatusOK, "Access Denied", serviceUnsupportedRegion},
		{http.StatusOK, "TikTok is not available in your region", serviceUnsupportedRegion},
		{http.StatusInternalServerError, "", serviceFailed},
	}
	for _, testCase := range cases {
		got := tikTokStatus(&ProbeResult{StatusCode: testCase.code, Body: testCase.body})
		if got != testCase.want {
			t.Errorf("tikTokStatus(%d, %q) = %q, want %q", testCase.code, testCase.body, got, testCase.want)
		}
	}
}

func TestTikTokRegionReadsTheAppContext(t *testing.T) {
	const cluster = `{"idc":"no1a","vdc":"no1a","region":"EU-TTP2","vregion":"EU-TTP2"}`
	page := cluster + `{"__DEFAULT_SCOPE__":{"webapp.app-context":{"language":"en","region":"GB","appId":1233}}}`
	if got := tikTokRegion(page); got != "GB" {
		t.Errorf("region = %q, want the visitor's country rather than the serving cluster", got)
	}
	if got := tikTokRegion(cluster); got != "" {
		t.Errorf("region = %q, want empty without the app context", got)
	}
	if got := tikTokRegion(`{"webapp.app-context":{"region":"zh-Hant-TW"}}`); got != "" {
		t.Errorf("region = %q, want a locale left unread rather than its language", got)
	}
}

func TestBilibiliStatusReadsTheLeadingCode(t *testing.T) {
	cases := map[string]string{
		`{"code":0,"message":"success","result":{"code":0,"accept_format":"hdf`: serviceAvailable,
		`{"code":-10403,"message":"region locked"}`:                             serviceUnsupportedRegion,
		`{"code":-412,"message":"request blocked"}`:                             serviceFailed,
		`{"message":"success","result":{"code":0}}`:                             serviceFailed,
		"": serviceFailed,
	}
	for body, want := range cases {
		if got := bilibiliStatus(body); got != want {
			t.Errorf("bilibiliStatus(%q) = %q, want %q", body, got, want)
		}
	}
}

func TestSpotifyRegionPrefersTheRedirectedPath(t *testing.T) {
	redirected := &ProbeResult{Url: "https://www.spotify.com/de-de/", Body: `{"countryCode":"US"}`}
	if got := spotifyRegion(redirected); got != "de" {
		t.Errorf("region = %q, want the path's country", got)
	}
	unredirected := &ProbeResult{
		Url:  "https://www.spotify.com/api/content/v1/country-selector",
		Body: `{"countryCode":"SE"}`,
	}
	if got := spotifyRegion(unredirected); got != "SE" {
		t.Errorf("region = %q, want the payload's country", got)
	}
}

func TestDisneyAndPrimePatterns(t *testing.T) {
	if got := firstSubmatch(disneyAssertionPattern, `{"assertion":"abc.def"}`); got != "abc.def" {
		t.Errorf("assertion = %q", got)
	}
	if got := firstSubmatch(disneyRefreshPattern, `{"refresh_token":"tok123"}`); got != "tok123" {
		t.Errorf("refresh token = %q", got)
	}
	if got := firstSubmatch(disneySupportedPattern, `{"inSupportedLocation":false}`); got != "false" {
		t.Errorf("supported = %q", got)
	}
	if got := firstSubmatch(primeRegionPattern, `{"currentTerritory":"NL"}`); got != "NL" {
		t.Errorf("territory = %q", got)
	}
}

func TestClaudeItemReportsTheAddressTheServiceSaw(t *testing.T) {
	item := claudeItem(&ProbeResult{StatusCode: 200, Body: "fl=abc\nip=198.51.100.9\nloc=US\n"})
	if item.Ip != "198.51.100.9" || item.Region != "US" || item.Status != serviceAvailable {
		t.Errorf("item = %+v, want the trace's address and region", item)
	}
}

func TestChatGptItemIsAvailableWhenTheTraceAnswers(t *testing.T) {
	item := chatGptItem(&ProbeResult{StatusCode: 200, Body: "ip=2001:db8::7\nloc=JP\n"})
	if item.Status != serviceAvailable || item.Ip != "2001:db8::7" || item.Region != "JP" {
		t.Errorf("item = %+v, want it available with the trace's address and region", item)
	}
	if item := chatGptItem(&ProbeResult{StatusCode: 403}); item.Status != serviceRestricted {
		t.Errorf("status = %q, want %q for a refused request", item.Status, serviceRestricted)
	}
	if item := chatGptItem(&ProbeResult{Error: probeErrorTimeout}); item.Status != serviceTimeout {
		t.Errorf("status = %q, want %q without an answer", item.Status, serviceTimeout)
	}
}

func TestTraceIpKeepsOnlyAnAddress(t *testing.T) {
	for body, want := range map[string]string{
		"ip=203.0.113.7\n":          "203.0.113.7",
		"ip=::ffff:203.0.113.7\n":   "203.0.113.7",
		"ip=2001:db8::1\n":          "2001:db8::1",
		"ip=<html>blocked\n":        "",
		"ip=\nloc=US\n":             "",
		"loc=US\n":                  "",
		"<html>ip=203.0.113.7</>\n": "",
	} {
		if got := traceIp(body); got != want {
			t.Errorf("traceIp(%q) = %q, want %q", body, got, want)
		}
	}
}
