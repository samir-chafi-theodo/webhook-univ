FROM mirror.gcr.io/library/golang:1.24-alpine AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /out/theodo-policy-injector .

FROM mirror.gcr.io/library/alpine:3.21
COPY --from=build /out/theodo-policy-injector /theodo-policy-injector
USER 65532:65532
EXPOSE 8443
ENTRYPOINT ["/theodo-policy-injector"]
