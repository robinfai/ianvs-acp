use super::event_queue::{bounded_event_envelope, event_queue};
use super::projection::{
    normalize_session_title, project_available_commands, project_render_updates,
    project_tool_render_metadata, strip_non_render_fields,
};
use super::{
    EVENT_RETAINED_BYTES_MAX, EVENT_SINGLE_BYTES_MAX, ProjectedSessionNotification,
    RENDER_SNAPSHOT_CHUNK_MAX_UPDATES, RENDER_SNAPSHOT_CHUNK_TARGET_BYTES, RenderRouter,
    RenderUpdate, RenderUpdateKind, ReplayRenderProjection, RuntimeEvent, RuntimeEventEnvelope,
    RuntimeHandle, SESSION_TITLE_MAX_CHARACTERS, drop_staged_config_notification,
    project_filesystem_permission, project_permission_request, project_session_config_options,
    project_session_modes, project_session_notification, project_terminal_permission,
    read_bounded_utf8_line,
};
use crate::SessionUpdateKind;
use agent_client_protocol::schema::v1::{
    AvailableCommand, AvailableCommandInput, AvailableCommandsUpdate, PermissionOption,
    PermissionOptionKind, RequestPermissionRequest, SessionConfigOption, SessionMode,
    SessionModeState, SessionNotification, SessionUpdate as AcpSessionUpdate, ToolCallUpdate,
    ToolCallUpdateFields, UnstructuredCommandInput,
};
use std::sync::Arc;
use std::sync::mpsc;
use std::time::Duration;

#[test]
fn runtime_join_disconnects_a_full_event_queue_before_waiting() {
    let (command_sender, command_receiver) = tokio::sync::mpsc::channel(1);
    let (sink, event_receiver) = event_queue(1, EVENT_RETAINED_BYTES_MAX);
    let (blocked_sender, blocked_receiver) = mpsc::sync_channel(0);
    let worker = std::thread::spawn(move || {
        let _command_receiver = command_receiver;
        sink.emit(RuntimeEvent::StderrLog {
            line: "first".to_string(),
        });
        blocked_sender.send(()).unwrap();
        sink.emit(RuntimeEvent::StderrLog {
            line: "second".to_string(),
        });
    });
    blocked_receiver
        .recv_timeout(Duration::from_secs(1))
        .unwrap();
    let runtime = RuntimeHandle {
        shutdown: Arc::new(tokio::sync::Notify::new()),
        command_sender: Some(command_sender),
        events: Some(event_receiver),
        worker: Some(worker),
    };
    let (finished_sender, finished_receiver) = mpsc::sync_channel(0);
    std::thread::spawn(move || {
        let result = runtime.join();
        finished_sender.send(result).unwrap();
    });
    finished_receiver
        .recv_timeout(Duration::from_secs(1))
        .expect("runtime join must release blocked event producers")
        .unwrap();
}

#[test]
fn event_byte_budget_blocks_until_the_receiver_releases_retained_bytes() {
    let event = RuntimeEvent::StderrLog {
        line: "x".repeat(512),
    };
    let retained_bytes = bounded_event_envelope(1, event.clone()).1;
    let (sink, receiver) = event_queue(8, retained_bytes + retained_bytes / 2);
    let (first_sent, first_received) = mpsc::sync_channel(0);
    let (finished_sender, finished_receiver) = mpsc::sync_channel(0);
    std::thread::spawn(move || {
        sink.emit(event.clone());
        first_sent.send(()).unwrap();
        sink.emit(event);
        finished_sender.send(()).unwrap();
    });
    first_received.recv_timeout(Duration::from_secs(1)).unwrap();
    assert!(
        finished_receiver
            .recv_timeout(Duration::from_millis(50))
            .is_err(),
        "the second event must wait for retained-byte budget"
    );

    assert!(matches!(
        receiver.recv_timeout(Duration::from_secs(1)).unwrap().event,
        RuntimeEvent::StderrLog { .. }
    ));
    finished_receiver
        .recv_timeout(Duration::from_secs(1))
        .expect("dequeue must release retained-byte budget");
    assert!(matches!(
        receiver.recv_timeout(Duration::from_secs(1)).unwrap().event,
        RuntimeEvent::StderrLog { .. }
    ));
}

#[test]
fn runtime_join_wakes_a_producer_waiting_for_event_byte_budget() {
    let event = RuntimeEvent::StderrLog {
        line: "x".repeat(512),
    };
    let retained_bytes = bounded_event_envelope(1, event.clone()).1;
    let (sink, event_receiver) = event_queue(8, retained_bytes + retained_bytes / 2);
    let (command_sender, command_receiver) = tokio::sync::mpsc::channel(1);
    let (first_sent, first_received) = mpsc::sync_channel(0);
    let worker = std::thread::spawn(move || {
        let _command_receiver = command_receiver;
        sink.emit(event.clone());
        first_sent.send(()).unwrap();
        sink.emit(event);
    });
    first_received.recv_timeout(Duration::from_secs(1)).unwrap();
    let runtime = RuntimeHandle {
        shutdown: Arc::new(tokio::sync::Notify::new()),
        command_sender: Some(command_sender),
        events: Some(event_receiver),
        worker: Some(worker),
    };
    let (finished_sender, finished_receiver) = mpsc::sync_channel(0);
    std::thread::spawn(move || {
        finished_sender.send(runtime.join()).unwrap();
    });
    finished_receiver
        .recv_timeout(Duration::from_secs(1))
        .expect("runtime join must wake byte-budget producers")
        .unwrap();
}

#[test]
fn oversized_single_event_is_replaced_before_queueing() {
    let (envelope, retained_bytes) = bounded_event_envelope(
        1,
        RuntimeEvent::StderrLog {
            line: "x".repeat(EVENT_SINGLE_BYTES_MAX + 1),
        },
    );
    assert!(retained_bytes < EVENT_SINGLE_BYTES_MAX);
    assert!(matches!(
        envelope.event,
        RuntimeEvent::RuntimeError { ref code, .. }
            if code == "event_projection_too_large"
    ));
}

#[test]
fn oversized_success_replacement_preserves_request_id() {
    let (envelope, retained_bytes) = bounded_event_envelope(
        1,
        RuntimeEvent::SessionUpdate {
            update: crate::SessionUpdate {
                session_id: "fixture-session".to_string(),
                kind: SessionUpdateKind::SessionCreated,
                text: None,
                request_id: Some("create-oversized".to_string()),
                payload: Some(serde_json::json!({
                    "value": "x".repeat(EVENT_SINGLE_BYTES_MAX + 1),
                })),
            },
        },
    );
    assert!(retained_bytes < EVENT_SINGLE_BYTES_MAX);
    assert!(matches!(
        envelope.event,
        RuntimeEvent::RuntimeError {
            request_id: Some(ref request_id),
            ref code,
            ..
        } if request_id == "create-oversized" && code == "event_projection_too_large"
    ));
}

#[test]
fn oversized_runtime_error_is_truncated_without_losing_request_id() {
    let (sink, receiver) = event_queue(1, EVENT_RETAINED_BYTES_MAX);
    sink.error(
        Some("list-oversized".to_string()),
        "c".repeat(EVENT_SINGLE_BYTES_MAX),
        "界".repeat(EVENT_SINGLE_BYTES_MAX),
        true,
    );
    let envelope = receiver.recv_timeout(Duration::from_secs(1)).unwrap();
    assert!(serde_json::to_vec(&envelope).unwrap().len() < EVENT_SINGLE_BYTES_MAX);
    assert!(matches!(
        envelope.event,
        RuntimeEvent::RuntimeError {
            request_id: Some(ref request_id),
            ref code,
            ref message,
            ..
        } if request_id == "list-oversized"
            && code.len() <= super::EVENT_ERROR_CODE_MAX_BYTES
            && message.len() <= super::EVENT_ERROR_MESSAGE_MAX_BYTES
            && message.is_char_boundary(message.len())
    ));
}

#[test]
fn bounded_line_reader_rejects_before_growing_past_the_limit() {
    futures::executor::block_on(async {
        let mut reader =
            futures::io::BufReader::new(futures::io::Cursor::new(b"12345\nnext\r\n".to_vec()));
        let error = read_bounded_utf8_line(&mut reader, 4)
            .await
            .expect_err("oversized line");
        assert_eq!(error.kind(), std::io::ErrorKind::InvalidData);

        let mut reader =
            futures::io::BufReader::new(futures::io::Cursor::new(b"1234\r\nnext\n".to_vec()));
        assert_eq!(
            read_bounded_utf8_line(&mut reader, 5).await.unwrap(),
            Some("1234".to_string())
        );
        assert_eq!(
            read_bounded_utf8_line(&mut reader, 5).await.unwrap(),
            Some("next".to_string())
        );
    });
}

#[test]
fn permission_projection_rejects_oversized_raw_input_and_option_floods() {
    let oversized_raw_input = RequestPermissionRequest::new(
        "session-1",
        ToolCallUpdate::new(
            "tool-1",
            ToolCallUpdateFields::new().raw_input(serde_json::json!({
                "payload": "x".repeat(super::PERMISSION_MAX_RAW_INPUT_BYTES),
            })),
        ),
        vec![PermissionOption::new(
            "allow",
            "Allow",
            PermissionOptionKind::AllowOnce,
        )],
    );
    assert!(project_permission_request("request-1", &oversized_raw_input).is_err());

    let option_flood = RequestPermissionRequest::new(
        "session-1",
        ToolCallUpdate::new("tool-1", ToolCallUpdateFields::new()),
        (0..=super::PERMISSION_MAX_OPTIONS)
            .map(|index| {
                PermissionOption::new(
                    format!("option-{index}"),
                    format!("Option {index}"),
                    PermissionOptionKind::AllowOnce,
                )
            })
            .collect(),
    );
    assert!(project_permission_request("request-2", &option_flood).is_err());
}

#[test]
fn terminal_permission_projection_discloses_bounded_environment() {
    let approval = crate::TerminalApproval {
        approval_id: "approval-1".to_string(),
        session_id: "session-1".to_string(),
        command: vec!["git".to_string(), "status".to_string()],
        environment: vec![crate::TerminalEnvironmentVariable {
            name: "LD_PRELOAD".to_string(),
            value: "/workspace/injected.so".to_string(),
        }],
        cwd: "/workspace".to_string(),
    };
    let projection = project_terminal_permission(&approval).unwrap();
    assert_eq!(
        projection.raw_input.as_ref().unwrap()["environment"][0]["name"],
        "LD_PRELOAD"
    );
    assert_eq!(
        projection.raw_input.as_ref().unwrap()["environment"][0]["value"],
        "/workspace/injected.so"
    );
}

#[test]
fn filesystem_permission_projection_discloses_write_preview_and_read_range() {
    let write = crate::FilesystemApproval {
        approval_id: "write-1".to_string(),
        session_id: "session-1".to_string(),
        kind: crate::FilesystemOperationKind::Write,
        path: "/workspace/main.rs".to_string(),
        line: None,
        limit: None,
        write_bytes: Some(12),
        content_preview: Some("fn main() {}".to_string()),
        content_truncated: Some(false),
    };
    let projection = project_filesystem_permission(&write).unwrap();
    let input = projection.raw_input.unwrap();
    assert_eq!(input["writeBytes"], 12);
    assert_eq!(input["contentPreview"], "fn main() {}");
    assert_eq!(input["contentTruncated"], false);

    let read = crate::FilesystemApproval {
        approval_id: "read-1".to_string(),
        session_id: "session-1".to_string(),
        kind: crate::FilesystemOperationKind::Read,
        path: "/workspace/main.rs".to_string(),
        line: Some(20),
        limit: Some(5),
        write_bytes: None,
        content_preview: None,
        content_truncated: None,
    };
    let input = project_filesystem_permission(&read)
        .unwrap()
        .raw_input
        .unwrap();
    assert_eq!(input["line"], 20);
    assert_eq!(input["limit"], 5);
}

#[test]
fn session_config_projection_rejects_oversized_strings_and_total_bytes() {
    let oversized_name = SessionConfigOption::boolean(
        "bounded",
        "x".repeat(super::SESSION_CONFIG_MAX_TEXT_BYTES + 1),
        false,
    );
    assert!(project_session_config_options(Some(&[oversized_name])).is_err());

    let options = (0..40)
        .map(|index| {
            SessionConfigOption::boolean(format!("option-{index}"), "Option", false)
                .description("x".repeat(super::SESSION_CONFIG_MAX_TEXT_BYTES))
        })
        .collect::<Vec<_>>();
    assert!(project_session_config_options(Some(&options)).is_err());
}

#[test]
fn failed_session_completion_drops_its_staged_config_before_retry() {
    let mut staged =
        std::collections::HashMap::from([("retry-session".to_string(), (Vec::new(), 42_usize))]);
    let mut bytes = 42_usize;
    drop_staged_config_notification(&mut staged, &mut bytes, "retry-session");
    assert!(staged.is_empty());
    assert_eq!(bytes, 0);
}

#[test]
fn modes_and_commands_reject_aggregate_projection_over_budget() {
    let modes = SessionModeState::new(
        "mode-0",
        (0..40)
            .map(|index| {
                SessionMode::new(
                    format!("mode-{index}"),
                    format!(
                        "{index}-{}",
                        "x".repeat(super::SESSION_MODE_TEXT_MAX_BYTES - 8)
                    ),
                )
            })
            .collect(),
    );
    assert!(project_session_modes(&modes).is_err());

    let commands = (0..80)
        .map(|index| {
            AvailableCommand::new(
                format!("command-{index}"),
                "x".repeat(super::AVAILABLE_COMMAND_DESCRIPTION_MAX_BYTES),
            )
        })
        .collect::<Vec<_>>();
    assert!(project_available_commands(&commands).is_err());
}

#[test]
fn session_titles_are_normalized_and_bounded() {
    let long_title = format!(
        "  {}\nignored  ",
        "会".repeat(SESSION_TITLE_MAX_CHARACTERS + 44)
    );

    let normalized = normalize_session_title(&long_title).expect("title");

    assert_eq!(normalized.chars().count(), SESSION_TITLE_MAX_CHARACTERS);
    assert!(normalized.ends_with('…'));
    assert_eq!(
        normalize_session_title("  Slow\n\nstartup\t diagnosis  ").as_deref(),
        Some("Slow startup diagnosis")
    );
    assert_eq!(normalize_session_title(" \n\t "), None);
}

#[test]
fn render_projection_removes_protocol_only_fields_recursively() {
    let mut value = serde_json::json!({
        "toolCallId": "tool-1",
        "_meta": {"huge": "invisible"},
        "content": [{
            "type": "content",
            "annotations": {"audience": ["assistant"]},
            "content": {
                "type": "image",
                "data": "AA==",
                "mimeType": "image/png",
                "_meta": {"private": true}
            }
        }]
    });

    strip_non_render_fields(&mut value);

    let encoded = serde_json::to_string(&value).unwrap();
    assert!(!encoded.contains("_meta"));
    assert!(!encoded.contains("annotations"));
    assert_eq!(value["toolCallId"], "tool-1");
    assert_eq!(value["content"][0]["content"]["data"], "AA==");
}

#[test]
fn aggregate_tool_metadata_omission_preserves_identity_and_status() {
    let metadata = project_tool_render_metadata(serde_json::json!({
        "toolCallId": "tool-1",
        "status": "completed",
        "kind": "edit",
        "title": "x".repeat(super::RENDER_TITLE_MAX_BYTES - 2),
        "rawInput": "x".repeat(super::RENDER_TOOL_DETAIL_MAX_BYTES - 2),
        "rawOutput": "x".repeat(super::RENDER_TOOL_DETAIL_MAX_BYTES - 2),
        "locations": "x".repeat(super::RENDER_TOOL_DETAIL_MAX_BYTES - 2),
        "content": "x".repeat(super::RENDER_TOOL_CONTENT_MAX_BYTES - 2),
    }))
    .unwrap()
    .unwrap();
    assert_eq!(metadata["toolCallId"], "tool-1");
    assert_eq!(metadata["status"], "completed");
    assert!(serde_json::to_vec(&metadata).unwrap().len() <= super::RENDER_METADATA_MAX_BYTES);
    assert!(
        ["rawOutput", "content", "rawInput", "locations"]
            .iter()
            .any(|field| metadata[*field]["type"] == "omitted")
    );
}

#[test]
fn oversized_live_text_is_utf8_safely_split_before_event_queueing() {
    let text = "界".repeat(super::RENDER_TEXT_CHUNK_MAX_BYTES);
    let updates = project_render_updates(
        "session-1".to_string(),
        RenderUpdateKind::AssistantText,
        text.clone(),
        None,
    );
    assert!(updates.len() > 1);
    assert_eq!(
        updates
            .iter()
            .map(|update| update.text.as_str())
            .collect::<String>(),
        text
    );
    for update in updates {
        let (envelope, retained_bytes) =
            bounded_event_envelope(1, RuntimeEvent::RenderUpdate { update });
        assert!(retained_bytes < EVENT_SINGLE_BYTES_MAX);
        assert!(matches!(envelope.event, RuntimeEvent::RenderUpdate { .. }));
    }
}

#[test]
fn replay_does_not_coalesce_content_metadata_past_its_budget() {
    let mut projection = ReplayRenderProjection::default();
    for suffix in ["a", "b"] {
        let _ = projection.push(RenderUpdate {
            session_id: "session-1".to_string(),
            kind: RenderUpdateKind::UserMessage,
            text: suffix.to_string(),
            metadata: Some(serde_json::json!({
                "contentBlocks": [{"data": "x".repeat(600 * 1024)}],
            })),
        });
    }
    assert_eq!(projection.updates.len(), 2);
    for update in projection.updates {
        assert!(serde_json::to_vec(&update).unwrap().len() < EVENT_SINGLE_BYTES_MAX);
    }
}

#[test]
fn available_commands_project_to_bounded_session_state() {
    let notification = SessionNotification::new(
        "session-1",
        AcpSessionUpdate::AvailableCommandsUpdate(AvailableCommandsUpdate::new(vec![
            AvailableCommand::new("review", "Review the current change.").input(
                AvailableCommandInput::Unstructured(UnstructuredCommandInput::new("[focus]")),
            ),
        ])),
    );

    let projected = project_session_notification(notification)
        .expect("valid command update")
        .expect("projected command update");
    let ProjectedSessionNotification::Control(update) = projected else {
        panic!("expected control update");
    };

    assert_eq!(update.kind, SessionUpdateKind::CommandsChanged);
    let commands = update.payload.unwrap()["availableCommands"]
        .as_array()
        .unwrap()
        .clone();
    assert_eq!(commands.len(), 1);
    assert_eq!(commands[0]["name"], "review");
    assert_eq!(commands[0]["description"], "Review the current change.");
    assert_eq!(commands[0]["input"]["hint"], "[focus]");
    assert!(!commands[0].to_string().contains("_meta"));
}

#[test]
fn replay_projection_coalesces_text_and_merges_tool_updates_in_rust() {
    let mut projection = ReplayRenderProjection {
        request_id: "restore-1".to_string(),
        updates: Vec::new(),
        ..ReplayRenderProjection::default()
    };
    for text in ["hel", "lo"] {
        let _ = projection.push(RenderUpdate {
            session_id: "session-1".to_string(),
            kind: RenderUpdateKind::AssistantText,
            text: text.to_string(),
            metadata: None,
        });
    }
    let _ = projection.push(RenderUpdate {
        session_id: "session-1".to_string(),
        kind: RenderUpdateKind::ToolCall,
        text: "Read file".to_string(),
        metadata: Some(serde_json::json!({
            "toolCallId": "tool-1",
            "status": "in_progress"
        })),
    });
    let _ = projection.push(RenderUpdate {
        session_id: "session-1".to_string(),
        kind: RenderUpdateKind::ToolCall,
        text: String::new(),
        metadata: Some(serde_json::json!({
            "toolCallId": "tool-1",
            "status": "completed",
            "rawOutput": "done"
        })),
    });

    assert_eq!(projection.updates.len(), 2);
    assert_eq!(projection.updates[0].text, "hello");
    assert_eq!(projection.updates[1].text, "Read file");
    assert_eq!(
        projection.updates[1].metadata.as_ref().unwrap()["status"],
        "completed"
    );
    assert_eq!(
        projection.updates[1].metadata.as_ref().unwrap()["rawOutput"],
        "done"
    );
}

#[test]
fn foreground_replay_transfers_completed_turn_before_finish() {
    let (sink, receiver) = event_queue(16, EVENT_RETAINED_BYTES_MAX);
    let router = RenderRouter::new(sink);
    router.begin_replay("session-1".to_string(), "restore-1".to_string());

    for turn in 0..8 {
        for (kind, text) in [
            (RenderUpdateKind::UserMessage, format!("question {turn}")),
            (RenderUpdateKind::AssistantText, format!("answer {turn}")),
        ] {
            router.route(RenderUpdate {
                session_id: "session-1".to_string(),
                kind,
                text,
                metadata: None,
            });
        }
    }
    assert!(receiver.try_recv().is_err());

    router.route(RenderUpdate {
        session_id: "session-1".to_string(),
        kind: RenderUpdateKind::UserMessage,
        text: "final question".to_string(),
        metadata: None,
    });
    let first = receiver.try_recv().expect("completed replay turn");
    let RuntimeEvent::RenderSnapshotChunk {
        chunk_index,
        is_last,
        updates,
        ..
    } = first.event
    else {
        panic!("unexpected runtime event");
    };
    assert_eq!(chunk_index, 0);
    assert!(!is_last);
    assert_eq!(updates.len(), RENDER_SNAPSHOT_CHUNK_MAX_UPDATES);
    assert_eq!(updates[0].text, "question 0");
    assert_eq!(updates[15].text, "answer 7");

    router.route(RenderUpdate {
        session_id: "session-1".to_string(),
        kind: RenderUpdateKind::AssistantText,
        text: "final answer".to_string(),
        metadata: None,
    });
    router.finish_replay("session-1", "restore-1");

    let final_chunk = receiver.try_recv().expect("final replay turn");
    let RuntimeEvent::RenderSnapshotChunk {
        chunk_index,
        is_last,
        updates,
        ..
    } = final_chunk.event
    else {
        panic!("unexpected runtime event");
    };
    assert_eq!(chunk_index, 1);
    assert!(is_last);
    assert_eq!(updates.len(), 2);
    assert_eq!(updates[0].text, "final question");
    assert_eq!(updates[1].text, "final answer");
    assert!(receiver.try_recv().is_err());
}

#[test]
fn background_recovery_replay_never_crosses_the_event_queue() {
    let (sink, receiver) = event_queue(16, EVENT_RETAINED_BYTES_MAX);
    let router = RenderRouter::new(sink);
    router.begin_recovery_replay("session-1".to_string(), "recovery:1".to_string());

    for (kind, text) in [
        (RenderUpdateKind::UserMessage, "first question"),
        (RenderUpdateKind::AssistantText, "first answer"),
        (RenderUpdateKind::UserMessage, "second question"),
    ] {
        router.route(RenderUpdate {
            session_id: "session-1".to_string(),
            kind,
            text: text.to_string(),
            metadata: None,
        });
    }
    assert!(receiver.try_recv().is_err());

    router.abort_replay("recovery:1");
    assert!(receiver.try_recv().is_err());
}

#[test]
fn replay_snapshot_is_split_before_the_ffi_queue() {
    let (sink, receiver) = event_queue(16, EVENT_RETAINED_BYTES_MAX);
    let router = RenderRouter::new(sink);
    let updates = (0..=(RENDER_SNAPSHOT_CHUNK_MAX_UPDATES * 2))
        .map(|index| RenderUpdate {
            session_id: "session-1".to_string(),
            kind: RenderUpdateKind::AssistantText,
            text: index.to_string(),
            metadata: None,
        })
        .collect();

    router.emit_snapshot_chunks("restore-1", "session-1", 0, true, updates);

    let envelopes = receiver.try_iter().collect::<Vec<RuntimeEventEnvelope>>();
    assert_eq!(envelopes.len(), 3);
    for (index, envelope) in envelopes.iter().enumerate() {
        let RuntimeEvent::RenderSnapshotChunk {
            chunk_index,
            is_last,
            updates,
            ..
        } = &envelope.event
        else {
            panic!("unexpected event: {:?}", envelope.event);
        };
        assert_eq!(*chunk_index as usize, index);
        assert_eq!(*is_last, index == 2);
        assert!(updates.len() <= RENDER_SNAPSHOT_CHUNK_MAX_UPDATES);
        let encoded_bytes = serde_json::to_vec(updates).unwrap().len();
        assert!(encoded_bytes <= RENDER_SNAPSHOT_CHUNK_TARGET_BYTES);
    }
}

#[test]
fn replay_snapshot_is_split_by_render_byte_budget() {
    let (sink, receiver) = event_queue(16, EVENT_RETAINED_BYTES_MAX);
    let router = RenderRouter::new(sink);
    let updates = (0..4)
        .map(|_| RenderUpdate {
            session_id: "session-1".to_string(),
            kind: RenderUpdateKind::AssistantText,
            text: "x".repeat(RENDER_SNAPSHOT_CHUNK_TARGET_BYTES / 3),
            metadata: None,
        })
        .collect();

    router.emit_snapshot_chunks("restore-1", "session-1", 0, true, updates);

    let envelopes = receiver.try_iter().collect::<Vec<RuntimeEventEnvelope>>();
    assert_eq!(envelopes.len(), 2);
    for envelope in envelopes {
        let RuntimeEvent::RenderSnapshotChunk { updates, .. } = envelope.event else {
            panic!("unexpected runtime event");
        };
        assert_eq!(updates.len(), 2);
        assert!(serde_json::to_vec(&updates).unwrap().len() <= RENDER_SNAPSHOT_CHUNK_TARGET_BYTES);
    }
}
