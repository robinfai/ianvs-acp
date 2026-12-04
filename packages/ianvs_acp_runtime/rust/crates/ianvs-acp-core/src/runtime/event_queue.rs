use super::{
    EVENT_ERROR_CODE_MAX_BYTES, EVENT_ERROR_MESSAGE_MAX_BYTES, EVENT_SINGLE_BYTES_MAX,
    RuntimeEvent, RuntimeEventEnvelope, truncate_utf8,
};
use std::sync::mpsc::{self, Receiver, RecvTimeoutError, SyncSender, TryRecvError};
use std::sync::{Arc, Condvar, Mutex};
use std::time::Duration;

pub(super) fn event_queue(
    count_capacity: usize,
    byte_capacity: usize,
) -> (EventSink, EventReceiver) {
    let (sender, receiver) = mpsc::sync_channel(count_capacity);
    let budget = Arc::new(EventQueueBudget::new(byte_capacity));
    (
        EventSink {
            sender,
            budget: Arc::clone(&budget),
            next_sequence: Arc::new(Mutex::new(1)),
        },
        EventReceiver { receiver, budget },
    )
}

#[derive(Clone)]
pub(super) struct EventSink {
    sender: SyncSender<QueuedRuntimeEvent>,
    budget: Arc<EventQueueBudget>,
    next_sequence: Arc<Mutex<u64>>,
}

impl EventSink {
    pub(super) fn emit(&self, event: RuntimeEvent) {
        let mut next_sequence = self
            .next_sequence
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        let sequence = *next_sequence;
        *next_sequence = next_sequence.saturating_add(1);
        let (envelope, retained_bytes) = bounded_event_envelope(sequence, event);
        // Count and retained-byte blocking are both intentional. The sequence
        // lock remains held so concurrent PTY, stderr, and protocol producers
        // cannot enqueue out of order while one producer waits for budget.
        if !self.budget.reserve(retained_bytes) {
            return;
        }
        let _ = self.sender.send(QueuedRuntimeEvent {
            envelope: Some(envelope),
            retained_bytes,
            budget: Arc::clone(&self.budget),
        });
    }

    pub(super) fn error(
        &self,
        request_id: Option<String>,
        code: impl Into<String>,
        message: impl Into<String>,
        recoverable: bool,
    ) {
        self.emit(RuntimeEvent::RuntimeError {
            request_id,
            code: truncate_utf8(code.into(), EVENT_ERROR_CODE_MAX_BYTES),
            message: truncate_utf8(message.into(), EVENT_ERROR_MESSAGE_MAX_BYTES),
            recoverable,
        });
    }
}

struct EventQueueBudget {
    max_bytes: usize,
    state: Mutex<EventQueueBudgetState>,
    available: Condvar,
}

#[derive(Default)]
struct EventQueueBudgetState {
    retained_bytes: usize,
    closed: bool,
}

impl EventQueueBudget {
    fn new(max_bytes: usize) -> Self {
        Self {
            max_bytes,
            state: Mutex::new(EventQueueBudgetState::default()),
            available: Condvar::new(),
        }
    }

    // Once accounting is uncertain, reject new reservations. Teardown must
    // still be able to release queued events and wake blocked producers.
    fn close_poisoned(
        error: std::sync::PoisonError<std::sync::MutexGuard<'_, EventQueueBudgetState>>,
    ) -> std::sync::MutexGuard<'_, EventQueueBudgetState> {
        let mut state = error.into_inner();
        state.closed = true;
        state
    }

    fn reserve(&self, bytes: usize) -> bool {
        let mut state = self.state.lock().unwrap_or_else(Self::close_poisoned);
        while !state.closed && bytes > self.max_bytes.saturating_sub(state.retained_bytes) {
            state = self
                .available
                .wait(state)
                .unwrap_or_else(Self::close_poisoned);
        }
        if state.closed {
            return false;
        }
        state.retained_bytes = state.retained_bytes.saturating_add(bytes);
        true
    }

    fn release(&self, bytes: usize) {
        let mut state = self.state.lock().unwrap_or_else(Self::close_poisoned);
        state.retained_bytes = state.retained_bytes.saturating_sub(bytes);
        self.available.notify_all();
    }

    fn close(&self) {
        let mut state = self.state.lock().unwrap_or_else(Self::close_poisoned);
        state.closed = true;
        self.available.notify_all();
    }
}

struct QueuedRuntimeEvent {
    envelope: Option<RuntimeEventEnvelope>,
    retained_bytes: usize,
    budget: Arc<EventQueueBudget>,
}

impl QueuedRuntimeEvent {
    fn into_envelope(mut self) -> RuntimeEventEnvelope {
        self.envelope
            .take()
            .expect("queued event must have an envelope")
    }
}

impl Drop for QueuedRuntimeEvent {
    fn drop(&mut self) {
        self.budget.release(self.retained_bytes);
    }
}

pub(super) struct EventReceiver {
    receiver: Receiver<QueuedRuntimeEvent>,
    budget: Arc<EventQueueBudget>,
}

impl EventReceiver {
    pub(super) fn try_recv(&self) -> Result<RuntimeEventEnvelope, TryRecvError> {
        self.receiver
            .try_recv()
            .map(QueuedRuntimeEvent::into_envelope)
    }

    pub(super) fn recv_timeout(
        &self,
        timeout: Duration,
    ) -> Result<RuntimeEventEnvelope, RecvTimeoutError> {
        self.receiver
            .recv_timeout(timeout)
            .map(QueuedRuntimeEvent::into_envelope)
    }

    #[cfg(test)]
    pub(super) fn try_iter(&self) -> impl Iterator<Item = RuntimeEventEnvelope> + '_ {
        std::iter::from_fn(|| self.try_recv().ok())
    }
}

impl Drop for EventReceiver {
    fn drop(&mut self) {
        self.budget.close();
    }
}

pub(super) fn bounded_event_envelope(
    sequence: u64,
    event: RuntimeEvent,
) -> (RuntimeEventEnvelope, usize) {
    let request_id = runtime_event_request_id(&event);
    let mut envelope = RuntimeEventEnvelope::new(sequence, event);
    let encoded = serde_json::to_vec(&envelope);
    let should_replace = match encoded.as_ref() {
        Ok(encoded) => encoded.len() > EVENT_SINGLE_BYTES_MAX,
        Err(_) => true,
    };
    if should_replace {
        let observed_bytes = encoded.as_ref().map_or(0, Vec::len);
        envelope = RuntimeEventEnvelope::new(
            sequence,
            RuntimeEvent::RuntimeError {
                request_id,
                code: "event_projection_too_large".to_string(),
                message: format!(
                    "runtime event exceeded the {EVENT_SINGLE_BYTES_MAX}-byte queue policy (observed {observed_bytes} bytes)"
                ),
                recoverable: false,
            },
        );
    }
    let retained_bytes = serde_json::to_vec(&envelope)
        .map_or(EVENT_SINGLE_BYTES_MAX, |encoded| encoded.len())
        .max(1);
    (envelope, retained_bytes)
}

fn runtime_event_request_id(event: &RuntimeEvent) -> Option<String> {
    match event {
        RuntimeEvent::SessionUpdate { update } => update.request_id.clone(),
        RuntimeEvent::RenderSnapshotChunk { request_id, .. }
        | RuntimeEvent::SessionCatalog { request_id, .. }
        | RuntimeEvent::AuthenticationChanged { request_id, .. } => Some(request_id.clone()),
        RuntimeEvent::PermissionRequest { request } => Some(request.request_id.clone()),
        RuntimeEvent::RuntimeError { request_id, .. } => request_id.clone(),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::EventQueueBudget;
    #[test]
    fn poisoned_queue_budget_allows_teardown() {
        let budget = EventQueueBudget::new(8);
        assert!(budget.reserve(8));
        assert!(
            std::panic::catch_unwind(|| {
                let _state = budget.state.lock().unwrap();
                panic!("poison the queue budget");
            })
            .is_err()
        );
        budget.release(8);
        assert!(!budget.reserve(1));
        budget.close();
    }
}
