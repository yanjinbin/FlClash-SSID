package core

import (
	"archive/zip"
	"bytes"
	_ "embed"
	"errors"
	"fmt"
	"io"
	"os"
	"path"
	"path/filepath"
	"strings"
	"sync"

	"github.com/metacubex/mihomo/config"
	"github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/hub/route"
)

const defaultExternalUIPath = "ui"

//go:embed assets/zashboard.zip
var embeddedExternalUI []byte

var externalUIMu sync.Mutex

// ensureExternalUI guarantees that whenever the external controller is active,
// its UI directory contains a valid index.html and mihomo's router has uiPath
// registered before the HTTP server starts serving /ui/.
func ensureExternalUI(controller *config.Controller) {
	if controller == nil {
		return
	}
	if controller.ExternalUI == "" && controller.ExternalController != "" {
		controller.ExternalUI = defaultExternalUIPath
	}
	if controller.ExternalUI == "" {
		return
	}

	uiDir := constant.Path.Resolve(controller.ExternalUI)
	if controller.ExternalUIName != "" {
		uiDir = filepath.Join(uiDir, controller.ExternalUIName)
	}

	externalUIMu.Lock()
	if !hasValidExternalUI(uiDir) {
		if err := extractEmbeddedExternalUI(uiDir, embeddedExternalUI); err != nil {
			logError("extract embedded external UI to %s failed: %v", uiDir, err)
		}
	}
	externalUIMu.Unlock()

	route.SetUIPath(controller.ExternalUI)
}

func hasValidExternalUI(dir string) bool {
	info, err := os.Stat(filepath.Join(dir, "index.html"))
	return err == nil && !info.IsDir() && info.Size() > 0
}

func extractEmbeddedExternalUI(destDir string, archive []byte) error {
	if len(archive) == 0 {
		return errors.New("embedded external UI archive is empty")
	}
	reader, err := zip.NewReader(bytes.NewReader(archive), int64(len(archive)))
	if err != nil {
		return fmt.Errorf("open embedded UI archive: %w", err)
	}

	parentDir := filepath.Dir(destDir)
	if err := os.MkdirAll(parentDir, 0o755); err != nil {
		return fmt.Errorf("create parent directory: %w", err)
	}
	tmpDir, err := os.MkdirTemp(parentDir, ".ui-fallback-*")
	if err != nil {
		return fmt.Errorf("create staging directory: %w", err)
	}
	defer func() {
		if tmpDir != "" {
			_ = os.RemoveAll(tmpDir)
		}
	}()

	prefix := commonZipRoot(reader.File)
	for _, f := range reader.File {
		rel := strings.TrimPrefix(path.Clean(strings.ReplaceAll(f.Name, "\\", "/")), "/")
		if prefix != "" {
			rel = strings.TrimPrefix(rel, prefix)
		}
		if rel == "" || rel == "." {
			continue
		}
		if strings.HasPrefix(rel, "../") || rel == ".." {
			return fmt.Errorf("illegal path in UI archive: %q", f.Name)
		}

		target := filepath.Join(tmpDir, filepath.FromSlash(rel))
		if !strings.HasPrefix(target, tmpDir+string(filepath.Separator)) {
			return fmt.Errorf("path escapes staging directory: %q", f.Name)
		}

		if f.FileInfo().IsDir() {
			if err := os.MkdirAll(target, 0o755); err != nil {
				return err
			}
			continue
		}
		if err := os.MkdirAll(filepath.Dir(target), 0o755); err != nil {
			return err
		}
		if err := extractZipFile(f, target); err != nil {
			return err
		}
	}

	if !hasValidExternalUI(tmpDir) {
		return errors.New("embedded UI archive does not contain index.html")
	}
	if err := os.RemoveAll(destDir); err != nil {
		return fmt.Errorf("remove broken UI directory: %w", err)
	}
	if err := os.Rename(tmpDir, destDir); err != nil {
		return fmt.Errorf("install UI directory: %w", err)
	}
	tmpDir = ""
	return nil
}

func commonZipRoot(files []*zip.File) string {
	var root string
	for _, f := range files {
		clean := strings.TrimPrefix(path.Clean(strings.ReplaceAll(f.Name, "\\", "/")), "/")
		if clean == "" || clean == "." {
			continue
		}
		first, _, hasSlash := strings.Cut(clean, "/")
		if !hasSlash && !f.FileInfo().IsDir() {
			return ""
		}
		if root == "" {
			root = first
		} else if root != first {
			return ""
		}
	}
	if root == "" {
		return ""
	}
	return root + "/"
}

func extractZipFile(f *zip.File, target string) error {
	src, err := f.Open()
	if err != nil {
		return err
	}
	defer func() { _ = src.Close() }()

	dst, err := os.OpenFile(target, os.O_CREATE|os.O_WRONLY|os.O_TRUNC, 0o644)
	if err != nil {
		return err
	}
	if _, err := io.Copy(dst, src); err != nil {
		_ = dst.Close()
		return err
	}
	return dst.Close()
}
