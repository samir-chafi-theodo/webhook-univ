// Package jsonpatch décrit une opération JSONPatch (RFC 6902) telle que
// l'attend l'API server dans AdmissionResponse.Patch.
package jsonpatch

type Operation struct {
	Op    string `json:"op"`
	Path  string `json:"path"`
	Value any    `json:"value,omitempty"`
}
