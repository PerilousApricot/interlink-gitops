// Minimal ext_proc full-duplex echo server: receives headers + body chunks,
// echoes body chunks back verbatim with matching end_of_stream. No decisions.
package main

import (
	"os"
	"strconv"
	"time"
	"context"
	"io"
	"log"
	"net"

	extProcPb "github.com/envoyproxy/go-control-plane/envoy/service/ext_proc/v3"
	"google.golang.org/grpc"
	"google.golang.org/grpc/health"
	healthpb "google.golang.org/grpc/health/grpc_health_v1"
)

type srv struct {
	extProcPb.UnimplementedExternalProcessorServer
}

func (s *srv) Process(stream extProcPb.ExternalProcessor_ProcessServer) error {
	for {
		req, err := stream.Recv()
		if err == io.EOF {
			return nil
		}
		if err != nil {
			return err
		}
		switch r := req.Request.(type) {
		case *extProcPb.ProcessingRequest_RequestHeaders:
			log.Printf("headers received")
			if err := stream.Send(&extProcPb.ProcessingResponse{
				Response: &extProcPb.ProcessingResponse_RequestHeaders{
					RequestHeaders: &extProcPb.HeadersResponse{
						Response: &extProcPb.CommonResponse{},
					},
				},
			}); err != nil {
				return err
			}
		case *extProcPb.ProcessingRequest_RequestBody:
			body := r.RequestBody.GetBody()
			eos := r.RequestBody.GetEndOfStream()
			log.Printf("body chunk received len=%d eos=%v", len(body), eos)
			if d := os.Getenv("ECHO_DELAY_MS"); d != "" {
				ms, _ := strconv.Atoi(d)
				time.Sleep(time.Duration(ms) * time.Millisecond)
			}
			mut := &extProcPb.BodyMutation{
				Mutation: &extProcPb.BodyMutation_StreamedResponse{
					StreamedResponse: &extProcPb.StreamedBodyResponse{
						Body:        body,
						EndOfStream: eos,
					},
				},
			}
			if os.Getenv("ECHO_MODE") == "plain" {
				mut = &extProcPb.BodyMutation{
					Mutation: &extProcPb.BodyMutation_Body{Body: body},
				}
			}
			if err := stream.Send(&extProcPb.ProcessingResponse{
				Response: &extProcPb.ProcessingResponse_RequestBody{
					RequestBody: &extProcPb.BodyResponse{
						Response: &extProcPb.CommonResponse{BodyMutation: mut},
					},
				},
			}); err != nil {
				return err
			}
		case *extProcPb.ProcessingRequest_RequestTrailers:
			log.Printf("trailers received (ignored)")
		default:
			log.Printf("unhandled request type %T", r)
		}
	}
}

func main() {
	_ = context.Background()
	lis, err := net.Listen("tcp", ":9000")
	if err != nil {
		log.Fatal(err)
	}
	g := grpc.NewServer()
	extProcPb.RegisterExternalProcessorServer(g, &srv{})
	h := health.NewServer()
	healthpb.RegisterHealthServer(g, h)
	h.SetServingStatus("", healthpb.HealthCheckResponse_SERVING)
	log.Println("echo-extproc listening on :9000")
	log.Fatal(g.Serve(lis))
}
