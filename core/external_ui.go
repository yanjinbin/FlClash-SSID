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
	"strconv"
	"strings"
	"sync"

	"github.com/metacubex/mihomo/config"
	"github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/hub/route"
)

const (
	defaultExternalUIPath = "ui"
	externalUIVersionFile = ".zashboard-version"
)

//go:embed assets/zashboard.zip
var embeddedExternalUI []byte

//go:embed assets/zashboard_version.txt
var embeddedExternalUIVersionRaw string

var externalUIMu sync.Mutex

func embeddedExternalUIVersion() string {
	return strings.TrimSpace(embeddedExternalUIVersionRaw)
}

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

	version := embeddedExternalUIVersion()
	externalUIMu.Lock()
	if shouldExtractEmbeddedExternalUI(uiDir, version) {
		if err := extractEmbeddedExternalUI(uiDir, embeddedExternalUI, version); err != nil {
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

func readExternalUIVersion(dir string) string {
	data, err := os.ReadFile(filepath.Join(dir, externalUIVersionFile))
	if err != nil {
		return ""
	}
	return strings.TrimSpace(string(data))
}

func isLegacyZashboardIndex(dir string) bool {
	data, err := os.ReadFile(filepath.Join(dir, "index.html"))
	if err != nil {
		return false
	}
	return strings.Contains(strings.ToLower(string(data)), "<title>zashboard</title>")
}

func shouldExtractEmbeddedExternalUI(dir, embeddedVersion string) bool {
	if !hasValidExternalUI(dir) {
		return true
	}
	installed := readExternalUIVersion(dir)
	if installed == "" {
		return isLegacyZashboardIndex(dir)
	}
	if embeddedVersion == "" {
		return false
	}
	return compareExternalUIVersion(embeddedVersion, installed) > 0
}

type semver struct {
	major int
	minor int
	patch int
	pre   []string
}

func parseExternalUIVersion(raw string) (semver, bool) {
	trimmed := strings.TrimPrefix(strings.TrimSpace(raw), "v")
	if trimmed == "" {
		return semver{}, false
	}
	trimmed, _, _ = strings.Cut(trimmed, "+")
	corePart, prePart, hasPre := strings.Cut(trimmed, "-")
	parts := strings.Split(corePart, ".")
	if len(parts) != 3 {
		return semver{}, false
	}
	major, err1 := strconv.Atoi(parts[0])
	minor, err2 := strconv.Atoi(parts[1])
	patch, err3 := strconv.Atoi(parts[2])
	if err1 != nil || err2 != nil || err3 != nil {
		return semver{}, false
	}
	var pre []string
	if hasPre && prePart != "" {
		pre = strings.Split(prePart, ".")
	}
	return semver{major: major, minor: minor, patch: patch, pre: pre}, true
}

func compareExternalUIVersion(a, b string) int {
	va, oka := parseExternalUIVersion(a)
	vb, okb := parseExternalUIVersion(b)
	if !oka || !okb {
		return 0
	}
	for _, pair := range [][2]int{{va.major, vb.major}, {va.minor, vb.minor}, {va.patch, vb.patch}} {
		if pair[0] != pair[1] {
			if pair[0] > pair[1] {
				return 1
			}
			return -1
		}
	}
	if len(va.pre) == 0 && len(vb.pre) == 0 {
		return 0
	}
	if len(va.pre) == 0 {
		return 1
	}
	if len(vb.pre) == 0 {
		return -1
	}
	for i := 0; i < len(va.pre) && i < len(vb.pre); i++ {
		if va.pre[i] == vb.pre[i] {
			continue
		}
		na, erra := strconv.Atoi(va.pre[i])
		nb, errb := strconv.Atoi(vb.pre[i])
		if erra == nil && errb == nil {
			if na > nb {
				return 1
			}
			return -1
		}
		if erra == nil {
			return -1
		}
		if errb == nil {
			return 1
		}
		if va.pre[i] > vb.pre[i] {
			return 1
		}
		return -1
	}
	if len(va.pre) > len(vb.pre) {
		return 1
	}
	if len(va.pre) < len(vb.pre) {
		return -1
	}
	return 0
}

func extractEmbeddedExternalUI(destDir string, archive []byte, version string) error {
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
	if version != "" {
		if err := os.WriteFile(filepath.Join(tmpDir, externalUIVersionFile), []byte(version+"\n"), 0o644); err != nil {
			return fmt.Errorf("write UI version marker: %w", err)
		}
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
