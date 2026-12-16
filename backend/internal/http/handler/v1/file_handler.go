package v1

import (
	"net/http"
	"strings"

	"github.com/kukusuyi/Questrace/backend/internal/domain/dto"
	"github.com/kukusuyi/Questrace/backend/internal/service"
)

type FileHandler struct {
	service *service.FileService
}

func NewFileHandler(service *service.FileService) *FileHandler {
	return &FileHandler{service: service}
}

func (h *FileHandler) UploadImage(w http.ResponseWriter, r *http.Request) {
	if err := r.ParseMultipartForm(16 << 20); err != nil {
		dto.HandleError(w, err)
		return
	}

	defer r.MultipartForm.RemoveAll()
	file, header, err := r.FormFile("file")
	if err != nil {
		dto.HandleError(w, err)
		return
	}
	defer file.Close()

	response, err := h.service.Upload(
		r.Context(),
		file,
		header,
		requestScheme(r),
		requestHost(r),
	)
	if err != nil {
		dto.HandleError(w, err)
		return
	}

	dto.WriteSuccess(w, response)
}

func requestScheme(r *http.Request) string {
	if r == nil {
		return "http"
	}

	if forwarded := strings.TrimSpace(r.Header.Get("X-Forwarded-Proto")); forwarded != "" {
		return forwarded
	}
	if r.TLS != nil {
		return "https"
	}
	return "http"
}

func requestHost(r *http.Request) string {
	if r == nil {
		return ""
	}

	if forwarded := strings.TrimSpace(r.Header.Get("X-Forwarded-Host")); forwarded != "" {
		return forwarded
	}
	return strings.TrimSpace(r.Host)
}

func (h *FileHandler) UploadDocument(w http.ResponseWriter, r *http.Request) {
	if err := r.ParseMultipartForm(16 << 20); err != nil {
		dto.HandleError(w, err)
		return
	}
	defer r.MultipartForm.RemoveAll()
	f, header, err := r.FormFile("file")
	if err != nil {
		dto.HandleError(w, err)
		return
	}
	defer f.Close()
	result, err := h.service.UploadDocument(r.Context(), f, header)
	if err != nil {
		dto.HandleError(w, err)
		return
	}
	dto.WriteSuccess(w, result)
}
