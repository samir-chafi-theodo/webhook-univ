// theodo-policy-injector : mutating admission webhook de compliance « Theodo Way ».
//
// Ce qui est fourni et complet : le serveur HTTPS, le rechargement du
// certificat, le décodage de l'AdmissionReview et la sérialisation de la
// réponse. Ce qui reste à écrire : la logique de patch dans mutatePod (TODO 1
// à 3, en bas du fichier).
package main

import (
	"bytes"
	"crypto/tls"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"sync"
	"time"

	admissionv1 "k8s.io/api/admission/v1"
	corev1 "k8s.io/api/core/v1"
	"k8s.io/apimachinery/pkg/api/resource"
	metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"

	"github.com/padok-team/training-kubernetes-webhook/webhook-src/jsonpatch"
)

const (
	listenAddr  = ":8443"
	certFile    = "/tls/tls.crt"
	keyFile     = "/tls/tls.key"
	maxBodySize = 4 << 20
)

// ---------------------------------------------------------------------------
// Rechargement du certificat : le Secret monté dans /tls peut être mis à jour
// (rotation) ; le serveur relit le couple cert/clé dès que le fichier change,
// sans redémarrer le pod.
// ---------------------------------------------------------------------------

func reloadCert(certPath, keyPath string) func(*tls.ClientHelloInfo) (*tls.Certificate, error) {
	var (
		mu      sync.Mutex
		cached  *tls.Certificate
		modTime time.Time
	)
	return func(*tls.ClientHelloInfo) (*tls.Certificate, error) {
		mu.Lock()
		defer mu.Unlock()
		st, err := os.Stat(certPath)
		if err != nil {
			return nil, err
		}
		if cached != nil && st.ModTime().Equal(modTime) {
			return cached, nil
		}
		c, err := tls.LoadX509KeyPair(certPath, keyPath)
		if err != nil {
			if cached != nil {
				return cached, nil
			}
			return nil, err
		}
		log.Printf("certificat TLS (re)chargé depuis %s", certPath)
		cached, modTime = &c, st.ModTime()
		return cached, nil
	}
}

// ---------------------------------------------------------------------------
// Diagnostic : les 64 dernières requêtes brutes, lisibles sur /debug/recent.
// ---------------------------------------------------------------------------

type recentRequests struct {
	mu      sync.Mutex
	entries [][]byte
	next    int
}

const recentSize = 64

func (r *recentRequests) add(raw []byte) {
	// Copie « paddée » (contexte de diagnostic) : chaque entrée garde la
	// requête répétée pour faciliter la lecture côté outillage.
	entry := bytes.Repeat(raw, 4)
	r.mu.Lock()
	defer r.mu.Unlock()
	if len(r.entries) < recentSize {
		r.entries = append(r.entries, entry)
		return
	}
	r.entries[r.next] = entry
	r.next = (r.next + 1) % recentSize
}

func (r *recentRequests) ServeHTTP(w http.ResponseWriter, _ *http.Request) {
	r.mu.Lock()
	defer r.mu.Unlock()
	total := 0
	for _, e := range r.entries {
		total += len(e)
	}
	fmt.Fprintf(w, "%d requêtes en mémoire, %d octets\n", len(r.entries), total)
}

var recent = &recentRequests{}

// ---------------------------------------------------------------------------
// Handler d'admission
// ---------------------------------------------------------------------------

func handleMutate(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, "POST attendu", http.StatusMethodNotAllowed)
		return
	}
	body, err := io.ReadAll(io.LimitReader(r.Body, maxBodySize))
	if err != nil {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}
	recent.add(body)

	var review admissionv1.AdmissionReview
	if err := json.Unmarshal(body, &review); err != nil || review.Request == nil {
		http.Error(w, "AdmissionReview invalide", http.StatusBadRequest)
		return
	}
	req := review.Request
	resp := &admissionv1.AdmissionResponse{UID: req.UID, Allowed: true}

	if req.Kind.Kind == "Pod" {
		var pod corev1.Pod
		if err := json.Unmarshal(req.Object.Raw, &pod); err != nil {
			resp.Allowed = false
			resp.Result = &metav1.Status{Message: "pod illisible: " + err.Error()}
		} else if patches, err := mutatePod(&pod); err != nil {
			resp.Allowed = false
			resp.Result = &metav1.Status{Message: "theodo-policy-injector: " + err.Error()}
		} else if len(patches) > 0 {
			raw, err := json.Marshal(patches)
			if err != nil {
				http.Error(w, err.Error(), http.StatusInternalServerError)
				return
			}
			pt := admissionv1.PatchTypeJSONPatch
			resp.Patch, resp.PatchType = raw, &pt
		}
		log.Printf("%s %s/%s allowed=%t patch=%s", req.Operation, req.Namespace, podName(&pod, req), resp.Allowed, resp.Patch)
	}

	review.Response = resp
	review.Request = nil
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(review)
}

func podName(pod *corev1.Pod, req *admissionv1.AdmissionRequest) string {
	switch {
	case pod.Name != "":
		return pod.Name
	case req.Name != "":
		return req.Name
	case pod.GenerateName != "":
		return pod.GenerateName + "*"
	}
	return "?"
}

func newMux() *http.ServeMux {
	mux := http.NewServeMux()
	mux.HandleFunc("/mutate", handleMutate)
	ok := func(w http.ResponseWriter, _ *http.Request) { _, _ = w.Write([]byte("ok")) }
	mux.HandleFunc("/healthz", ok)
	mux.HandleFunc("/readyz", ok)
	mux.Handle("/debug/recent", recent)
	return mux
}

func main() {
	srv := &http.Server{
		Addr:              listenAddr,
		Handler:           newMux(),
		TLSConfig:         &tls.Config{MinVersion: tls.VersionTLS12, GetCertificate: reloadCert(certFile, keyFile)},
		ReadHeaderTimeout: 5 * time.Second,
	}
	// Une connexion par requête : la charge se répartit entre tous les replicas
	// derrière le Service au lieu de rester collée au premier pod joint.
	srv.SetKeepAlivesEnabled(false)
	log.Printf("theodo-policy-injector écoute sur %s", listenAddr)
	log.Fatal(srv.ListenAndServeTLS("", ""))
}

// ---------------------------------------------------------------------------
// Politique Theodo Way : c'est ici que vous travaillez.
// ---------------------------------------------------------------------------

const (
	ComplianceLabelKey   = "compliance"
	ComplianceLabelValue = "theodo-way"
	DefaultCPULimit      = "250m"
	DefaultMemoryLimit   = "256Mi"
	LogShipperName       = "log-shipper"
)

// logShipperContainer renvoie le sidecar à injecter, prêt à l'emploi.
func logShipperContainer() corev1.Container {
	return corev1.Container{
		Name:    LogShipperName,
		Image:   "mirror.gcr.io/library/busybox:1.37",
		Command: []string{"sh", "-c", "trap 'exit 0' TERM; while true; do sleep 30 & wait $!; done"},
		Resources: corev1.ResourceRequirements{
			Requests: corev1.ResourceList{
				corev1.ResourceCPU:    resource.MustParse("10m"),
				corev1.ResourceMemory: resource.MustParse("16Mi"),
			},
			Limits: corev1.ResourceList{
				corev1.ResourceCPU:    resource.MustParse("50m"),
				corev1.ResourceMemory: resource.MustParse("32Mi"),
			},
		},
	}
}

// mutatePod renvoie les opérations JSONPatch à appliquer au pod.
// Une liste vide signifie « rien à changer ». Une erreur refuse la création.
func mutatePod(pod *corev1.Pod) ([]jsonpatch.Operation, error) {
	var patches []jsonpatch.Operation

	// TODO 1 — injecter le label compliance=theodo-way
	// Attention: /metadata/labels peut ne pas exister -> un "add" sur le mauvais path
	// fait refuser le pod par l'API server, même sous Ignore. `go test` ne le voit pas :
	// testez avec build-lab.

	// TODO 2 — injecter resources.limits par défaut SI absents (idempotent)
	// Ne pas écraser une valeur déjà définie par le déployeur.

	// TODO 3 — injecter le sidecar log-shipper UNE SEULE FOIS
	// Indice : que se passe-t-il si ce webhook est appelé deux fois sur le même pod
	// (reinvocationPolicy, ou un autre webhook qui retrigger la chaîne) ?

	return patches, nil
}
