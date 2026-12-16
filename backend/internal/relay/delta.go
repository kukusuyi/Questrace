// Package relay replicates the public data of one Questrace instance.
// Each entity keeps its ordinary numeric ID. The low 12 bits of newly
// allocated IDs identify the writer, so JSON references need no translation.
package relay

import (
	"database/sql/driver"
	"encoding/json"
	"errors"
	"reflect"
	"strconv"
	"strings"

	sqlite "modernc.org/sqlite"
)

type doc map[string]any
type edit struct {
	Path   []string `json:"p"`
	Value  any      `json:"v,omitempty"`
	Remove bool     `json:"d,omitempty"`
}
type patch []edit

func jsonText(v any) string { b, _ := json.Marshal(v); return string(b) }
func parse(s string) doc {
	var d doc
	json.Unmarshal([]byte(s), &d)
	return d
}

// Existing SQLite columns contain serialized JSON. Unpack only the large
// answer fields during comparison; keep the actual storage format unchanged.
func unpack(d doc) doc {
	if d == nil {
		return nil
	}
	out := doc{}
	for k, v := range d {
		if k == "answers_json" || k == "items_json" || k == "pages_json" {
			var a any
			if s, ok := v.(string); ok && json.Unmarshal([]byte(s), &a) == nil {
				v = a
			}
		}
		out[k] = v
	}
	return out
}
func pack(d doc) doc {
	for _, k := range []string{"answers_json", "items_json", "pages_json"} {
		if v, ok := d[k]; ok {
			if _, str := v.(string); !str {
				d[k] = jsonText(v)
			}
		}
	}
	return d
}
func delta(a, b doc) patch {
	var p patch
	if a == nil || b == nil {
		return patch{{Value: b, Remove: b == nil}}
	}
	var walk func(any, any, []string)
	walk = func(x, y any, path []string) {
		if reflect.DeepEqual(x, y) {
			return
		}
		child := func(k string) []string { return append(append([]string{}, path...), k) }
		if m, ok := x.(map[string]any); ok {
			if n, ok := y.(map[string]any); ok {
				for k, v := range n {
					if old, exists := m[k]; exists {
						walk(old, v, child(k))
					} else {
						p = append(p, edit{Path: child(k), Value: v})
					}
				}
				for k := range m {
					if _, exists := n[k]; !exists {
						p = append(p, edit{Path: child(k), Remove: true})
					}
				}
				return
			}
		}
		if m, ok := x.([]any); ok {
			if n, ok := y.([]any); ok && len(n) >= len(m) {
				for i, v := range n {
					if i < len(m) {
						walk(m[i], v, child(strconv.Itoa(i)))
					} else {
						p = append(p, edit{Path: child(strconv.Itoa(i)), Value: v})
					}
				}
				return
			}
		}
		p = append(p, edit{Path: path, Value: y})
	}
	walk(map[string]any(unpack(a)), map[string]any(unpack(b)), nil)
	return p
}

var errPatch = errors.New("无效的增量数据")

func apply(a doc, p patch) (doc, error) {
	d := unpack(a)
	for _, e := range p {
		if len(e.Path) == 0 {
			if e.Remove {
				d = nil
				continue
			}
			d = parse(jsonText(e.Value))
			if d == nil {
				return nil, errPatch
			}
			d = unpack(d)
			continue
		}
		if d == nil || len(e.Path) > 32 {
			return nil, errPatch
		}
		var set func(any, []string) (any, error)
		set = func(v any, path []string) (any, error) {
			if len(path) == 0 {
				return e.Value, nil
			}
			k := path[0]
			switch x := v.(type) {
			case map[string]any:
				if len(path) == 1 && e.Remove {
					delete(x, k)
					return x, nil
				}
				val, err := set(x[k], path[1:])
				x[k] = val
				return x, err
			case []any:
				i, err := strconv.Atoi(k)
				if err != nil || i < 0 || i > len(x) || e.Remove && len(path) == 1 {
					return nil, errPatch
				}
				if i == len(x) {
					x = append(x, nil)
				}
				val, err := set(x[i], path[1:])
				x[i] = val
				return x, err
			}
			return nil, errPatch
		}
		if _, err := set(map[string]any(d), e.Path); err != nil {
			return nil, err
		}
	}
	return pack(d), nil
}

func merge(base, local, remote doc) (doc, bool) {
	if reflect.DeepEqual(local, base) || reflect.DeepEqual(local, remote) {
		return remote, false
	}
	if reflect.DeepEqual(base, remote) {
		return local, false
	}
	if base == nil || local == nil || remote == nil {
		return local, true
	}
	for _, k := range []string{"is_deleted", "deleted_at", "is_active"} {
		if local[k] != remote[k] && (local[k] != base[k] || remote[k] != base[k]) {
			return local, true
		}
	}
	lp, rp := delta(base, local), delta(base, remote)
	var keep patch
	for _, l := range lp {
		if len(l.Path) > 0 && (l.Path[0] == "updated_at" || l.Path[0] == "revision") {
			continue
		}
		for _, r := range rp {
			n := min(len(l.Path), len(r.Path))
			if reflect.DeepEqual(l.Path[:n], r.Path[:n]) && !reflect.DeepEqual(l, r) {
				return local, true
			}
		}
		keep = append(keep, l)
	}
	v, err := apply(remote, keep)
	if err != nil {
		return local, true
	}
	return v, false
}
func init() {
	sqlite.MustRegisterDeterministicScalarFunction("sync_delta", 2, func(_ *sqlite.FunctionContext, a []driver.Value) (driver.Value, error) {
		old, _ := a[0].(string)
		next, _ := a[1].(string)
		return jsonText(delta(parse(old), parse(next))), nil
	})
}

func keys(s string) []string { return strings.Split(s, ",") }
