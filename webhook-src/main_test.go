package main

import (
	"net/http"
	"net/http/httptest"
	"testing"

	corev1 "k8s.io/api/core/v1"
)

func TestServerHealthz(t *testing.T) {
	srv := httptest.NewServer(newMux())
	defer srv.Close()
	for _, p := range []string{"/healthz", "/readyz"} {
		resp, err := http.Get(srv.URL + p)
		if err != nil {
			t.Fatal(err)
		}
		resp.Body.Close()
		if resp.StatusCode != http.StatusOK {
			t.Fatalf("%s: code %d", p, resp.StatusCode)
		}
	}
}

// Retirez le t.Skip pour tester votre mutatePod en local. Ce test ne remplace
// pas `make validate-build` : seul l'API server applique réellement le patch.
func TestMutatePodMinimal(t *testing.T) {
	t.Skip("à activer une fois les TODO écrits")
	pod := &corev1.Pod{Spec: corev1.PodSpec{Containers: []corev1.Container{{Name: "app", Image: "busybox"}}}}
	patches, err := mutatePod(pod)
	if err != nil {
		t.Fatal(err)
	}
	if len(patches) == 0 {
		t.Fatal("aucun patch produit pour un pod minimal")
	}
	for _, p := range patches {
		t.Logf("%s %s %v", p.Op, p.Path, p.Value)
	}
}
