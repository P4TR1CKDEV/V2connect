package engine

import (
	"fmt"
	"sync"
	"time"
)

// LogEntry represents a structured log line streamed to the UI over FFI.
type LogEntry struct {
	Seq       uint64 `json:"seq"`
	Timestamp string `json:"timestamp"`
	Level     string `json:"level"` // "INFO", "WARN", "ERROR", "DEBUG"
	Tag       string `json:"tag"`
	Message   string `json:"message"`
}

// RingLogger stores a thread-safe bounded history of structured log entries.
type RingLogger struct {
	mu      sync.Mutex
	entries []LogEntry
	maxSize int
	nextSeq uint64
}

func NewRingLogger(maxSize int) *RingLogger {
	if maxSize <= 0 {
		maxSize = 500
	}
	return &RingLogger{
		entries: make([]LogEntry, 0, maxSize),
		maxSize: maxSize,
	}
}

func (l *RingLogger) Log(level, tag, format string, args ...any) {
	l.mu.Lock()
	defer l.mu.Unlock()

	l.nextSeq++
	entry := LogEntry{
		Seq:       l.nextSeq,
		Timestamp: time.Now().Format("15:04:05.000"),
		Level:     level,
		Tag:       tag,
		Message:   fmt.Sprintf(format, args...),
	}
	if len(l.entries) >= l.maxSize {
		copy(l.entries, l.entries[1:])
		l.entries[len(l.entries)-1] = entry
	} else {
		l.entries = append(l.entries, entry)
	}
}

func (l *RingLogger) Info(tag, format string, args ...any)  { l.Log("INFO", tag, format, args...) }
func (l *RingLogger) Warn(tag, format string, args ...any)  { l.Log("WARN", tag, format, args...) }
func (l *RingLogger) Error(tag, format string, args ...any) { l.Log("ERROR", tag, format, args...) }
func (l *RingLogger) Debug(tag, format string, args ...any) { l.Log("DEBUG", tag, format, args...) }

// PollAfter returns all entries with Seq > afterSeq.
func (l *RingLogger) PollAfter(afterSeq uint64) []LogEntry {
	l.mu.Lock()
	defer l.mu.Unlock()

	out := make([]LogEntry, 0)
	for _, e := range l.entries {
		if e.Seq > afterSeq {
			out = append(out, e)
		}
	}
	return out
}

func (l *RingLogger) Clear() {
	l.mu.Lock()
	defer l.mu.Unlock()
	l.entries = l.entries[:0]
}
