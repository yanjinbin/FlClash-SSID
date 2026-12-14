package core

import (
	"io"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/metacubex/mihomo/config"
	"github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/hub/route"
)

func withTempHomeDir(t *testing.T) string {
	t.Helper()
	previous := constant.Path.HomeDir()
	dir := t.TempDir()
	constant.SetHomeDir(dir)
	t.Cleanup(func() { constant.SetHomeDir(previous) })
	return dir
}

func TestEnsureExternalUIExtractsEmbeddedBundleWhenMissing(t *testing.T) {
	home := withTempHomeDir(t)
	controller := &config.Controller{
		ExternalController: "127.0.0.1:9090",
	}

	ensureExternalUI(controller)

	if controller.ExternalUI != defaultExternalUIPath {
		t.Fatalf("ExternalUI = %q, want %q", controller.ExternalUI, defaultExternalUIPath)
	}
	indexPath := filepath.Join(home, defaultExternalUIPath, "index.html")
	body, err := os.ReadFile(indexPath)
	if err != nil {
		t.Fatalf("read extracted index.html: %v", err)
	}
	if !strings.Contains(strings.ToLower(string(body)), "<html") {
		t.Fatalf("extracted index.html does not look like HTML: %q", string(body))
	}
}

func TestEnsureExternalUIRepairsDirectoryMissingIndexHTML(t *testing.T) {
	home := withTempHomeDir(t)
	uiDir := filepath.Join(home, defaultExternalUIPath)
	if err := os.MkdirAll(uiDir, 0o755); err != nil {
		t.Fatalf("mkdir ui: %v", err)
	}
	if err := os.WriteFile(filepath.Join(uiDir, ".DS_Store"), []byte("junk"), 0o644); err != nil {
		t.Fatalf("write .DS_Store: %v", err)
	}

	controller := &config.Controller{
		ExternalController: "127.0.0.1:9090",
		ExternalUI:         defaultExternalUIPath,
	}
	ensureExternalUI(controller)

	if !hasValidExternalUI(uiDir) {
		t.Fatalf("ui directory %s still missing valid index.html after repair", uiDir)
	}
}

func TestEnsureExternalUIPreservesExistingValidUI(t *testing.T) {
	home := withTempHomeDir(t)
	uiDir := filepath.Join(home, defaultExternalUIPath)
	if err := os.MkdirAll(uiDir, 0o755); err != nil {
		t.Fatalf("mkdir ui: %v", err)
	}
	const customIndex = "<!doctype html><html><body>custom-ui</body></html>"
	if err := os.WriteFile(filepath.Join(uiDir, "index.html"), []byte(customIndex), 0o644); err != nil {
		t.Fatalf("write custom index.html: %v", err)
	}

	controller := &config.Controller{
		ExternalController: "127.0.0.1:9090",
		ExternalUI:         defaultExternalUIPath,
	}
	ensureExternalUI(controller)

	body, err := os.ReadFile(filepath.Join(uiDir, "index.html"))
	if err != nil {
		t.Fatalf("read index.html: %v", err)
	}
	if string(body) != customIndex {
		t.Fatalf("existing index.html was overwritten: got %q", string(body))
	}
}

func TestUpdateConfigServesLocalWebUIWithout404WhenExternalUIWasUnset(t *testing.T) {
	withTempHomeDir(t)
	probe, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("reserve a port: %v", err)
	}
	address := probe.Addr().String()
	_ = probe.Close()

	withCurrentConfig(t, &config.Config{
		General:    &config.General{},
		Controller: &config.Controller{},
	})
	t.Cleanup(func() { route.ReCreateServer(&route.Config{}) })

	secret := "s3cret"
	if err := updateConfig(&UpdateParams{ExternalController: &address, Secret: &secret}); err != nil {
		t.Fatalf("updateConfig error: %v", err)
	}

	deadline := time.Now().Add(3 * time.Second)
	for {
		resp, err := http.Get("http://" + address + "/ui/")
		if err == nil {
			body, _ := io.ReadAll(resp.Body)
			_ = resp.Body.Close()
			if resp.StatusCode != http.StatusOK {
				t.Fatalf("GET /ui/ status = %d, want 200 (body: %q)", resp.StatusCode, string(body))
			}
			if !strings.Contains(strings.ToLower(string(body)), "<html") {
				t.Fatalf("GET /ui/ body does not look like HTML: %q", string(body))
			}
			return
		}
		if time.Now().After(deadline) {
			t.Fatalf("GET /ui/ never became reachable: %v", err)
		}
		time.Sleep(50 * time.Millisecond)
	}
}
