package mlcore

import (
	"bytes"
	stdlog "log"
	"strings"
	"sync"

	"github.com/rs/zerolog"
	"github.com/rs/zerolog/log"
)

// LogCallback receives node log lines. Level uses zerolog's numbers: -1 trace, 0 debug,
// 1 info, 2 warn, 3 error, 4 fatal, 5 panic, 6 none.
type LogCallback interface {
	OnLog(level int, message string)
}

// SetLogCallback sends all node logs to cb instead of stderr. Call it before NewNode so the
// startup logs are included. The app writes them to the system log and its own log files.
func SetLogCallback(cb LogCallback) {
	logger := zerolog.New(&callbackWriter{cb: cb}).
		Level(zerolog.DebugLevel).
		With().
		Timestamp().
		Logger()
	log.Logger = logger
	stdlog.SetFlags(0)
	stdlog.SetOutput(logger)
}

// callbackWriter formats each event as one plain line. The app adds time and level itself.
type callbackWriter struct {
	cb  LogCallback
	mu  sync.Mutex
	buf bytes.Buffer
}

func (w *callbackWriter) Write(p []byte) (int, error) {
	return w.WriteLevel(zerolog.NoLevel, p)
}

func (w *callbackWriter) WriteLevel(level zerolog.Level, p []byte) (int, error) {
	w.mu.Lock()
	defer w.mu.Unlock()

	w.buf.Reset()
	console := zerolog.ConsoleWriter{
		Out:     &w.buf,
		NoColor: true,
		PartsExclude: []string{
			zerolog.TimestampFieldName,
			zerolog.LevelFieldName,
			zerolog.CallerFieldName,
		},
	}
	if _, err := console.Write(p); err != nil {
		// Not JSON, for example from the standard library logger: pass it through.
		w.buf.Reset()
		w.buf.Write(p)
	}
	w.cb.OnLog(int(level), strings.TrimSpace(w.buf.String()))
	return len(p), nil
}
