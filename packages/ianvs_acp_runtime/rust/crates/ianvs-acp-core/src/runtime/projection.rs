use super::{
    AUTH_METHOD_DESCRIPTION_MAX_BYTES, AUTH_METHOD_ID_MAX_BYTES, AUTH_METHOD_NAME_MAX_BYTES,
    AUTH_METHODS_MAX_ENTRIES, AUTH_METHODS_MAX_PROJECTION_BYTES,
    AVAILABLE_COMMAND_DESCRIPTION_MAX_BYTES, AVAILABLE_COMMAND_HINT_MAX_BYTES,
    AVAILABLE_COMMAND_NAME_MAX_BYTES, AVAILABLE_COMMANDS_MAX_ENTRIES,
    AVAILABLE_COMMANDS_MAX_PROJECTION_BYTES, AcpMcpServer, AcpSessionUpdate, AuthMethod,
    AuthMethodProjection, AvailableCommand, AvailableCommandInput, CapabilityProjection,
    ContentBlock, CreatedSession, EnvVariable, EventSink, HashSet, HttpHeader, McpServerHttp,
    McpServerLaunchConfig, McpServerSse, McpServerStdio, NewSessionResponse, OsStrExt,
    PERMISSION_MAX_OPTIONS, PERMISSION_MAX_PROJECTION_BYTES, PERMISSION_MAX_RAW_INPUT_BYTES,
    PERMISSION_MAX_TEXT_BYTES, Path, PermissionOptionKind, PermissionOptionProjection,
    PermissionRequestProjection, RENDER_METADATA_MAX_BYTES, RENDER_TEXT_CHUNK_MAX_BYTES,
    RENDER_TITLE_MAX_BYTES, RENDER_TOOL_CONTENT_MAX_BYTES, RENDER_TOOL_DETAIL_MAX_BYTES,
    RenderUpdate, RenderUpdateKind, RequestPermissionRequest, RuntimeEvent,
    SESSION_CATALOG_ENTRY_MAX_BYTES, SESSION_CATALOG_MAX_ADDITIONAL_DIRECTORIES,
    SESSION_CATALOG_METADATA_MAX_BYTES, SESSION_CATALOG_PATH_MAX_BYTES, SESSION_CONFIG_MAX_CHOICES,
    SESSION_CONFIG_MAX_OPTIONS, SESSION_CONFIG_MAX_PROJECTION_BYTES, SESSION_CONFIG_MAX_TEXT_BYTES,
    SESSION_ID_MAX_BYTES, SESSION_LIST_MAX_CURSOR_BYTES, SESSION_MODE_TEXT_MAX_BYTES,
    SESSION_MODES_MAX_ENTRIES, SESSION_MODES_MAX_PROJECTION_BYTES, SESSION_TITLE_MAX_CHARACTERS,
    SessionCatalogEntryProjection, SessionConfigChoiceProjection, SessionConfigKind,
    SessionConfigOption, SessionConfigOptionProjection, SessionConfigSelectOptions, SessionInfo,
    SessionModeProjection, SessionModeState, SessionModesProjection, SessionNotification,
    SessionSupport, SessionUpdate, SessionUpdateKind, StopReason, normalize_workspace_identity,
};

pub(super) fn project_session_info(
    session: SessionInfo,
) -> Result<SessionCatalogEntryProjection, String> {
    let session_id = bounded_protocol_text(
        &session.session_id.to_string(),
        "session catalog id",
        SESSION_ID_MAX_BYTES,
        false,
    )?;
    if session.cwd.as_os_str().as_bytes().len() > SESSION_CATALOG_PATH_MAX_BYTES {
        return Err("session catalog cwd exceeds the bounded path policy".to_string());
    }
    let cwd = normalize_workspace_identity(&session.cwd)
        .map_err(|error| error.to_string())?
        .display()
        .to_string();
    if session.additional_directories.len() > SESSION_CATALOG_MAX_ADDITIONAL_DIRECTORIES {
        return Err(format!(
            "session catalog entry exceeds {SESSION_CATALOG_MAX_ADDITIONAL_DIRECTORIES} additional directories"
        ));
    }
    let additional_directories = session
        .additional_directories
        .iter()
        .map(|path| {
            if path.as_os_str().as_bytes().len() > SESSION_CATALOG_PATH_MAX_BYTES {
                return Err("session catalog directory exceeds the bounded path policy".to_string());
            }
            normalize_workspace_identity(Path::new(path))
                .map(|normalized| normalized.display().to_string())
                .map_err(|error| error.to_string())
        })
        .collect::<Result<Vec<_>, _>>()?;
    let title = session.title.as_deref().and_then(normalize_session_title);
    let meta = session
        .meta
        .map(serde_json::to_value)
        .transpose()
        .map_err(|error| format!("invalid session catalog metadata: {error}"))?;
    if let Some(meta) = meta.as_ref()
        && serde_json::to_vec(meta)
            .map_err(|error| format!("invalid session catalog metadata: {error}"))?
            .len()
            > SESSION_CATALOG_METADATA_MAX_BYTES
    {
        return Err(format!(
            "session catalog metadata exceeds {SESSION_CATALOG_METADATA_MAX_BYTES} bytes"
        ));
    }
    let updated_at = session
        .updated_at
        .map(|value| {
            bounded_protocol_text(
                &value,
                "session catalog updated_at",
                SESSION_LIST_MAX_CURSOR_BYTES,
                true,
            )
        })
        .transpose()?;
    let projection = SessionCatalogEntryProjection {
        session_id,
        cwd,
        additional_directories,
        title,
        updated_at,
        meta,
    };
    let encoded_bytes = serde_json::to_vec(&projection)
        .map_err(|error| format!("failed to encode session catalog entry: {error}"))?
        .len();
    if encoded_bytes > SESSION_CATALOG_ENTRY_MAX_BYTES {
        return Err(format!(
            "session catalog entry exceeds {SESSION_CATALOG_ENTRY_MAX_BYTES} bytes"
        ));
    }
    Ok(projection)
}

pub(super) fn normalize_session_title(value: &str) -> Option<String> {
    let mut normalized = String::with_capacity(SESSION_TITLE_MAX_CHARACTERS);
    let mut character_count = 0_usize;
    let mut pending_space = false;
    let mut truncated = false;

    for character in value.chars() {
        if character.is_whitespace() || character.is_control() {
            if character_count > 0 {
                pending_space = true;
            }
            continue;
        }

        let required_characters = if pending_space { 2 } else { 1 };
        if character_count + required_characters > SESSION_TITLE_MAX_CHARACTERS {
            truncated = true;
            break;
        }
        if pending_space {
            normalized.push(' ');
            character_count += 1;
        }
        normalized.push(character);
        character_count += 1;
        pending_space = false;
    }

    if normalized.is_empty() {
        return None;
    }
    if truncated {
        if character_count == SESSION_TITLE_MAX_CHARACTERS {
            normalized.pop();
        }
        normalized.push('…');
    }
    Some(normalized)
}

pub(super) fn capability_projection(
    capabilities: &agent_client_protocol::schema::v1::AgentCapabilities,
    session_support: SessionSupport,
    auth_methods: Vec<AuthMethodProjection>,
    filesystem_read_text_file: bool,
    filesystem_write_text_file: bool,
    terminal: bool,
) -> CapabilityProjection {
    CapabilityProjection {
        agent_info: None,
        protocol_version: 1,
        // Host-facing capabilities are the intersection of the peer and core.
        load_session: session_support.load,
        list_sessions: session_support.list,
        fork_session: session_support.fork,
        resume_session: session_support.resume,
        close_session: session_support.close,
        delete_session: session_support.delete,
        logout: capabilities.auth.logout.is_some(),
        auth_methods,
        session_modes: false,
        session_config: false,
        prompt_image: capabilities.prompt_capabilities.image,
        prompt_audio: capabilities.prompt_capabilities.audio,
        embedded_context: capabilities.prompt_capabilities.embedded_context,
        mcp_capabilities: capabilities.mcp_capabilities.http || capabilities.mcp_capabilities.sse,
        mcp_http: capabilities.mcp_capabilities.http,
        mcp_sse: capabilities.mcp_capabilities.sse,
        additional_directories: capabilities
            .session_capabilities
            .additional_directories
            .is_some(),
        filesystem_read_text_file,
        filesystem_write_text_file,
        terminal,
    }
}

pub(super) fn project_mcp_servers(
    configured: &[McpServerLaunchConfig],
    capabilities: &agent_client_protocol::schema::v1::McpCapabilities,
) -> Result<Vec<AcpMcpServer>, String> {
    configured
        .iter()
        .map(|server| match server {
            McpServerLaunchConfig::Stdio {
                name,
                command,
                args,
                environment,
            } => Ok(AcpMcpServer::Stdio(
                McpServerStdio::new(name.clone(), command.clone())
                    .args(args.clone())
                    .env(
                        environment
                            .iter()
                            .map(|(name, value)| EnvVariable::new(name.clone(), value.clone()))
                            .collect(),
                    ),
            )),
            McpServerLaunchConfig::Http { name, url, headers } => {
                if !capabilities.http {
                    return Err(format!(
                        "agent does not support configured HTTP MCP server {name}"
                    ));
                }
                Ok(AcpMcpServer::Http(
                    McpServerHttp::new(name.clone(), url.clone()).headers(
                        headers
                            .iter()
                            .map(|(name, value)| HttpHeader::new(name.clone(), value.clone()))
                            .collect(),
                    ),
                ))
            }
            McpServerLaunchConfig::Sse { name, url, headers } => {
                if !capabilities.sse {
                    return Err(format!(
                        "agent does not support configured SSE MCP server {name}"
                    ));
                }
                Ok(AcpMcpServer::Sse(
                    McpServerSse::new(name.clone(), url.clone()).headers(
                        headers
                            .iter()
                            .map(|(name, value)| HttpHeader::new(name.clone(), value.clone()))
                            .collect(),
                    ),
                ))
            }
        })
        .collect()
}

pub(super) fn project_auth_methods(
    methods: &[AuthMethod],
) -> Result<Vec<AuthMethodProjection>, String> {
    if methods.len() > AUTH_METHODS_MAX_ENTRIES {
        return Err(format!(
            "agent initialize exceeds {AUTH_METHODS_MAX_ENTRIES} authentication methods"
        ));
    }
    let mut projected = Vec::with_capacity(methods.len());
    let mut ids = HashSet::with_capacity(methods.len());
    for method in methods {
        let id = bounded_protocol_text(
            &method.id().to_string(),
            "authentication method id",
            AUTH_METHOD_ID_MAX_BYTES,
            false,
        )?;
        if id.trim() != id {
            return Err(
                "authentication method id must not have surrounding whitespace".to_string(),
            );
        }
        if !ids.insert(id.clone()) {
            return Err(format!("duplicate authentication method id: {id}"));
        }
        let name = bounded_protocol_text(
            method.name().trim(),
            "authentication method name",
            AUTH_METHOD_NAME_MAX_BYTES,
            false,
        )?;
        let description = method
            .description()
            .map(str::trim)
            .filter(|value| !value.is_empty())
            .map(|value| {
                bounded_protocol_text(
                    value,
                    "authentication method description",
                    AUTH_METHOD_DESCRIPTION_MAX_BYTES,
                    false,
                )
            })
            .transpose()?;
        projected.push(AuthMethodProjection {
            id,
            name,
            description,
        });
        let projection_bytes = serde_json::to_vec(&projected)
            .map_err(|error| format!("authentication methods could not be serialized: {error}"))?
            .len();
        if projection_bytes > AUTH_METHODS_MAX_PROJECTION_BYTES {
            return Err(format!(
                "authentication methods exceed {AUTH_METHODS_MAX_PROJECTION_BYTES} projected bytes"
            ));
        }
    }
    Ok(projected)
}

pub(super) fn session_support(
    capabilities: &agent_client_protocol::schema::v1::AgentCapabilities,
) -> SessionSupport {
    SessionSupport {
        fork: capabilities.session_capabilities.fork.is_some(),
        load: capabilities.load_session,
        list: capabilities.session_capabilities.list.is_some(),
        resume: capabilities.session_capabilities.resume.is_some(),
        close: capabilities.session_capabilities.close.is_some(),
        delete: capabilities.session_capabilities.delete.is_some(),
    }
}

pub(super) fn project_created_session(
    response: &NewSessionResponse,
) -> Result<CreatedSession, String> {
    Ok(CreatedSession {
        session_id: bounded_protocol_text(
            &response.session_id.to_string(),
            "session id",
            SESSION_ID_MAX_BYTES,
            false,
        )?,
        modes: response
            .modes
            .as_ref()
            .map(project_session_modes)
            .transpose()?,
        config_options: project_session_config_options(response.config_options.as_deref())?,
    })
}

pub(super) fn project_session_config_options(
    options: Option<&[SessionConfigOption]>,
) -> Result<Vec<SessionConfigOptionProjection>, String> {
    let options = options.unwrap_or_default();
    if options.len() > SESSION_CONFIG_MAX_OPTIONS {
        return Err(format!(
            "session config exceeds {SESSION_CONFIG_MAX_OPTIONS} options"
        ));
    }
    let mut projected = Vec::with_capacity(options.len());
    let mut option_ids = HashSet::new();
    let mut choice_count = 0_usize;
    for option in options {
        let id = canonical_protocol_text(&option.id.to_string(), "session config id")?;
        if !option_ids.insert(id.clone()) {
            return Err(format!("duplicate session config id: {id}"));
        }
        let name = display_protocol_text(&option.name, &id, "session config name")?;
        let description =
            optional_protocol_text(option.description.as_deref(), "session config description")?;
        let category = option
            .category
            .as_ref()
            .and_then(|category| serde_json::to_value(category).ok())
            .and_then(|value| value.as_str().map(str::to_string));
        let kind = project_session_config_kind(&id, &option.kind)?;
        choice_count = choice_count.saturating_add(kind.choices.len());
        if choice_count > SESSION_CONFIG_MAX_CHOICES {
            return Err(format!(
                "session config exceeds {SESSION_CONFIG_MAX_CHOICES} choices"
            ));
        }
        projected.push(SessionConfigOptionProjection {
            id,
            name,
            option_type: kind.option_type.to_string(),
            current_value: kind.current_value,
            options: kind.choices,
            description,
            category,
        });
    }
    let encoded_bytes = serde_json::to_vec(&projected)
        .map_err(|error| format!("failed to encode session config projection: {error}"))?
        .len();
    if encoded_bytes > SESSION_CONFIG_MAX_PROJECTION_BYTES {
        return Err(format!(
            "session config projection exceeds {SESSION_CONFIG_MAX_PROJECTION_BYTES} bytes"
        ));
    }
    Ok(projected)
}

struct ProjectedSessionConfigKind {
    option_type: &'static str,
    current_value: serde_json::Value,
    choices: Vec<SessionConfigChoiceProjection>,
}

fn project_session_config_kind(
    id: &str,
    kind: &SessionConfigKind,
) -> Result<ProjectedSessionConfigKind, String> {
    match kind {
        SessionConfigKind::Boolean(value) => Ok(ProjectedSessionConfigKind {
            option_type: "boolean",
            current_value: serde_json::Value::Bool(value.current_value),
            choices: Vec::new(),
        }),
        SessionConfigKind::Select(value) => {
            let current = canonical_protocol_text(
                &value.current_value.to_string(),
                "session config current value",
            )?;
            let mut choices = Vec::new();
            match &value.options {
                SessionConfigSelectOptions::Ungrouped(values) => {
                    for choice in values {
                        choices.push(project_config_choice(choice, None, None)?);
                    }
                }
                SessionConfigSelectOptions::Grouped(groups) => {
                    for group in groups {
                        let group_id = canonical_protocol_text(
                            &group.group.to_string(),
                            "session config group id",
                        )?;
                        let group_name = display_protocol_text(
                            &group.name,
                            &group_id,
                            "session config group name",
                        )?;
                        for choice in &group.options {
                            choices.push(project_config_choice(
                                choice,
                                Some(group_id.clone()),
                                Some(group_name.clone()),
                            )?);
                        }
                    }
                }
                _ => {
                    return Err(format!(
                        "session config {id} uses an unsupported choice layout"
                    ));
                }
            }
            let choice_ids = choices
                .iter()
                .map(|choice| choice.value.as_str())
                .collect::<HashSet<_>>();
            if choice_ids.len() != choices.len() {
                return Err(format!("session config {id} repeats a choice value"));
            }
            if !choice_ids.contains(current.as_str()) {
                return Err(format!(
                    "session config {id} current value is not an advertised choice"
                ));
            }
            Ok(ProjectedSessionConfigKind {
                option_type: "select",
                current_value: serde_json::Value::String(current),
                choices,
            })
        }
        _ => Err(format!(
            "session config {id} uses an unsupported option type"
        )),
    }
}

fn project_config_choice(
    choice: &agent_client_protocol::schema::v1::SessionConfigSelectOption,
    group_id: Option<String>,
    group_name: Option<String>,
) -> Result<SessionConfigChoiceProjection, String> {
    let value = canonical_protocol_text(&choice.value.to_string(), "session config choice")?;
    Ok(SessionConfigChoiceProjection {
        name: display_protocol_text(&choice.name, &value, "session config choice name")?,
        value,
        description: optional_protocol_text(
            choice.description.as_deref(),
            "session config choice description",
        )?,
        group_id,
        group_name,
    })
}

pub(super) fn canonical_protocol_text(value: &str, label: &str) -> Result<String, String> {
    if value.is_empty()
        || value.trim() != value
        || value.len() > SESSION_CONFIG_MAX_TEXT_BYTES
        || value.as_bytes().contains(&0)
    {
        Err(format!("{label} must be canonical non-empty text"))
    } else {
        Ok(value.to_string())
    }
}

fn display_protocol_text(value: &str, fallback: &str, label: &str) -> Result<String, String> {
    let trimmed = value.trim();
    if trimmed.len() > SESSION_CONFIG_MAX_TEXT_BYTES || trimmed.as_bytes().contains(&0) {
        Err(format!("{label} exceeds the bounded session config policy"))
    } else if trimmed.is_empty() {
        Ok(fallback.to_string())
    } else {
        Ok(trimmed.to_string())
    }
}

fn optional_protocol_text(value: Option<&str>, label: &str) -> Result<Option<String>, String> {
    let Some(value) = value.map(str::trim).filter(|value| !value.is_empty()) else {
        return Ok(None);
    };
    if value.len() > SESSION_CONFIG_MAX_TEXT_BYTES || value.as_bytes().contains(&0) {
        return Err(format!("{label} exceeds the bounded session config policy"));
    }
    Ok(Some(value.to_string()))
}

pub(super) fn project_session_modes(
    modes: &SessionModeState,
) -> Result<SessionModesProjection, String> {
    if modes.available_modes.len() > SESSION_MODES_MAX_ENTRIES {
        return Err(format!(
            "session modes exceed {SESSION_MODES_MAX_ENTRIES} entries"
        ));
    }
    let current_mode_id = bounded_protocol_text(
        &modes.current_mode_id.to_string(),
        "current session mode id",
        SESSION_MODE_TEXT_MAX_BYTES,
        false,
    )?;
    let mut mode_ids = HashSet::new();
    let available_modes = modes
        .available_modes
        .iter()
        .map(|mode| {
            let id = bounded_protocol_text(
                &mode.id.to_string(),
                "session mode id",
                SESSION_MODE_TEXT_MAX_BYTES,
                false,
            )?;
            if !mode_ids.insert(id.clone()) {
                return Err(format!("duplicate session mode id: {id}"));
            }
            let name = mode.name.trim();
            let label = if name.is_empty() { &id } else { name };
            let label = bounded_protocol_text(
                label,
                "session mode label",
                SESSION_MODE_TEXT_MAX_BYTES,
                true,
            )?;
            Ok(SessionModeProjection { id, label })
        })
        .collect::<Result<Vec<_>, String>>()?;
    if !mode_ids.contains(&current_mode_id) {
        return Err("current session mode is not advertised".to_string());
    }
    let projection = SessionModesProjection {
        current_mode_id,
        available_modes,
    };
    let encoded_bytes = serde_json::to_vec(&projection)
        .map_err(|error| format!("failed to encode session modes projection: {error}"))?
        .len();
    if encoded_bytes > SESSION_MODES_MAX_PROJECTION_BYTES {
        return Err(format!(
            "session modes projection exceeds {SESSION_MODES_MAX_PROJECTION_BYTES} bytes"
        ));
    }
    Ok(projection)
}

pub(super) fn stop_reason_name(reason: StopReason) -> &'static str {
    match reason {
        StopReason::EndTurn => "end_turn",
        StopReason::MaxTokens => "max_tokens",
        StopReason::MaxTurnRequests => "max_turn_requests",
        StopReason::Refusal => "refusal",
        StopReason::Cancelled => "cancelled",
        _ => "other",
    }
}

pub(super) fn project_permission_request(
    request_id: &str,
    request: &RequestPermissionRequest,
) -> Result<PermissionRequestProjection, String> {
    if request.options.len() > PERMISSION_MAX_OPTIONS {
        return Err(format!(
            "permission request exceeds {PERMISSION_MAX_OPTIONS} options"
        ));
    }
    let session_id = permission_projection_text(&request.session_id.to_string(), "session id")?;
    let tool_call_id =
        permission_projection_text(&request.tool_call.tool_call_id.to_string(), "tool call id")?;
    let title = permission_projection_text(
        request
            .tool_call
            .fields
            .title
            .as_deref()
            .unwrap_or("Agent action"),
        "permission title",
    )?;
    let raw_input = request.tool_call.fields.raw_input.as_ref();
    if let Some(raw_input) = raw_input {
        let encoded = serde_json::to_vec(raw_input)
            .map_err(|error| format!("invalid permission raw input: {error}"))?;
        if encoded.len() > PERMISSION_MAX_RAW_INPUT_BYTES {
            return Err(format!(
                "permission raw input exceeds {PERMISSION_MAX_RAW_INPUT_BYTES} bytes"
            ));
        }
    }
    let options = request
        .options
        .iter()
        .map(|option| {
            Ok(PermissionOptionProjection {
                option_id: permission_projection_text(
                    &option.option_id.to_string(),
                    "permission option id",
                )?,
                label: permission_projection_text(&option.name, "permission option label")?,
                kind: permission_option_kind(option.kind).to_string(),
            })
        })
        .collect::<Result<Vec<_>, String>>()?;
    let projection = PermissionRequestProjection {
        request_id: permission_projection_text(request_id, "permission request id")?,
        session_id,
        tool_call_id,
        title,
        tool_kind: request.tool_call.fields.kind.map_or_else(
            || "other".to_string(),
            |kind| format!("{kind:?}").to_lowercase(),
        ),
        raw_input: raw_input.cloned(),
        options,
    };
    validate_permission_projection(&projection)?;
    Ok(projection)
}

pub(super) fn validate_permission_projection(
    projection: &PermissionRequestProjection,
) -> Result<(), String> {
    if let Some(raw_input) = projection.raw_input.as_ref() {
        let raw_input_bytes = serde_json::to_vec(raw_input)
            .map_err(|error| format!("failed to encode permission raw input: {error}"))?
            .len();
        if raw_input_bytes > PERMISSION_MAX_RAW_INPUT_BYTES {
            return Err(format!(
                "permission raw input exceeds {PERMISSION_MAX_RAW_INPUT_BYTES} bytes"
            ));
        }
    }
    let encoded_bytes = serde_json::to_vec(projection)
        .map_err(|error| format!("failed to encode permission projection: {error}"))?
        .len();
    if encoded_bytes > PERMISSION_MAX_PROJECTION_BYTES {
        return Err(format!(
            "permission projection exceeds {PERMISSION_MAX_PROJECTION_BYTES} bytes"
        ));
    }
    Ok(())
}

fn permission_projection_text(value: &str, label: &str) -> Result<String, String> {
    if value.len() > PERMISSION_MAX_TEXT_BYTES || value.as_bytes().contains(&0) {
        Err(format!(
            "{label} exceeds the bounded permission projection policy"
        ))
    } else {
        Ok(value.to_string())
    }
}

fn permission_option_kind(kind: PermissionOptionKind) -> &'static str {
    match kind {
        PermissionOptionKind::AllowOnce => "allow_once",
        PermissionOptionKind::AllowAlways => "allow_always",
        PermissionOptionKind::RejectOnce => "reject_once",
        PermissionOptionKind::RejectAlways => "reject_always",
        _ => "unknown",
    }
}

pub(super) enum ProjectedSessionNotification {
    Render(Vec<RenderUpdate>),
    Control(SessionUpdate),
    Config {
        session_id: String,
        options: Vec<SessionConfigOptionProjection>,
    },
}

#[allow(clippy::too_many_lines)]
pub(super) fn project_session_notification(
    notification: SessionNotification,
) -> Result<Option<ProjectedSessionNotification>, String> {
    let session_id = bounded_protocol_text(
        &notification.session_id.to_string(),
        "session notification id",
        SESSION_ID_MAX_BYTES,
        false,
    )?;
    let projection = match notification.update {
        AcpSessionUpdate::UserMessageChunk(chunk) => {
            let (text, metadata) = render_content(&chunk.content);
            ProjectedSessionNotification::Render(project_render_updates(
                session_id,
                RenderUpdateKind::UserMessage,
                text,
                metadata,
            ))
        }
        AcpSessionUpdate::AgentMessageChunk(chunk) => {
            let (text, metadata) = render_content(&chunk.content);
            ProjectedSessionNotification::Render(project_render_updates(
                session_id,
                RenderUpdateKind::AssistantText,
                text,
                metadata,
            ))
        }
        AcpSessionUpdate::AgentThoughtChunk(chunk) => {
            let (text, _) = render_content(&chunk.content);
            ProjectedSessionNotification::Render(project_render_updates(
                session_id,
                RenderUpdateKind::Thought,
                text,
                None,
            ))
        }
        AcpSessionUpdate::ToolCall(value) => {
            let title = bounded_protocol_text(
                &value.title,
                "tool call title",
                RENDER_TITLE_MAX_BYTES,
                true,
            )?;
            ProjectedSessionNotification::Render(vec![RenderUpdate {
                session_id,
                kind: RenderUpdateKind::ToolCall,
                text: title,
                metadata: project_tool_render_metadata(value)?,
            }])
        }
        AcpSessionUpdate::ToolCallUpdate(value) => {
            let title = bounded_protocol_text(
                value.fields.title.as_deref().unwrap_or_default(),
                "tool call update title",
                RENDER_TITLE_MAX_BYTES,
                true,
            )?;
            ProjectedSessionNotification::Render(vec![RenderUpdate {
                session_id,
                kind: RenderUpdateKind::ToolCall,
                text: title,
                metadata: project_tool_render_metadata(value)?,
            }])
        }
        AcpSessionUpdate::Plan(value) => {
            let mut metadata = serde_json::json!({ "entries": value.entries });
            strip_non_render_fields(&mut metadata);
            ProjectedSessionNotification::Render(vec![RenderUpdate {
                session_id,
                kind: RenderUpdateKind::Plan,
                text: String::new(),
                metadata: Some(bound_render_metadata(metadata, "plan")),
            }])
        }
        AcpSessionUpdate::CurrentModeUpdate(value) => {
            let mode_id = bounded_protocol_text(
                &value.current_mode_id.to_string(),
                "current session mode id",
                SESSION_MODE_TEXT_MAX_BYTES,
                false,
            )?;
            ProjectedSessionNotification::Control(SessionUpdate {
                session_id,
                kind: SessionUpdateKind::ModeChanged,
                text: None,
                request_id: None,
                payload: Some(serde_json::json!({
                    "modeId": mode_id,
                })),
            })
        }
        AcpSessionUpdate::ConfigOptionUpdate(value) => {
            let options = project_session_config_options(Some(&value.config_options))?;
            return Ok(Some(ProjectedSessionNotification::Config {
                session_id,
                options,
            }));
        }
        AcpSessionUpdate::AvailableCommandsUpdate(value) => {
            let commands = project_available_commands(&value.available_commands)?;
            ProjectedSessionNotification::Control(SessionUpdate {
                session_id,
                kind: SessionUpdateKind::CommandsChanged,
                text: None,
                request_id: None,
                payload: Some(serde_json::json!({
                    "availableCommands": commands,
                })),
            })
        }
        // Protocol notifications without a UI consumer never cross FFI.
        _ => return Ok(None),
    };
    Ok(Some(projection))
}

pub(super) fn project_available_commands(
    commands: &[AvailableCommand],
) -> Result<Vec<serde_json::Value>, String> {
    if commands.len() > AVAILABLE_COMMANDS_MAX_ENTRIES {
        return Err(format!(
            "available commands exceed {AVAILABLE_COMMANDS_MAX_ENTRIES} entries"
        ));
    }
    let mut names = HashSet::with_capacity(commands.len());
    let mut projected = Vec::with_capacity(commands.len());
    let mut projected_bytes = 2_usize;
    for command in commands {
        let name = bounded_protocol_text(
            &command.name,
            "available command name",
            AVAILABLE_COMMAND_NAME_MAX_BYTES,
            false,
        )?;
        if !names.insert(name.clone()) {
            return Err(format!("duplicate available command name: {name}"));
        }
        let description = bounded_protocol_text(
            &command.description,
            "available command description",
            AVAILABLE_COMMAND_DESCRIPTION_MAX_BYTES,
            true,
        )?;
        let input = match command.input.as_ref() {
            Some(AvailableCommandInput::Unstructured(input)) => Some(serde_json::json!({
                "hint": bounded_protocol_text(
                    &input.hint,
                    "available command input hint",
                    AVAILABLE_COMMAND_HINT_MAX_BYTES,
                    true,
                )?,
            })),
            // Future ACP input variants are intentionally omitted until the UI
            // has a bounded, typed projection for them.
            Some(_) | None => None,
        };
        let projection = serde_json::json!({
            "name": name,
            "description": description,
            "input": input,
        });
        let entry_bytes = serde_json::to_vec(&projection)
            .map_err(|error| format!("failed to encode available commands: {error}"))?
            .len();
        projected_bytes = projected_bytes
            .saturating_add(entry_bytes)
            .saturating_add(usize::from(!projected.is_empty()));
        if projected_bytes > AVAILABLE_COMMANDS_MAX_PROJECTION_BYTES {
            return Err(format!(
                "available commands projection exceeds {AVAILABLE_COMMANDS_MAX_PROJECTION_BYTES} bytes"
            ));
        }
        projected.push(projection);
    }
    Ok(projected)
}

pub(super) fn bounded_protocol_text(
    value: &str,
    label: &str,
    max_bytes: usize,
    allow_empty: bool,
) -> Result<String, String> {
    let trimmed = value.trim();
    if !allow_empty && (trimmed.is_empty() || trimmed != value) {
        return Err(format!("{label} must be canonical text"));
    }
    if trimmed.len() > max_bytes || trimmed.as_bytes().contains(&0) {
        return Err(format!("{label} exceeds {max_bytes} UTF-8 bytes"));
    }
    Ok(trimmed.to_string())
}

pub(super) fn emit_config_changed(
    sink: &EventSink,
    session_id: String,
    request_id: Option<String>,
    options: &[SessionConfigOptionProjection],
) {
    sink.emit(RuntimeEvent::SessionUpdate {
        update: SessionUpdate {
            session_id,
            kind: SessionUpdateKind::ConfigChanged,
            text: None,
            request_id,
            payload: Some(serde_json::json!({ "configOptions": options })),
        },
    });
}

fn render_content(content: &ContentBlock) -> (String, Option<serde_json::Value>) {
    if let ContentBlock::Text(text) = content {
        (text.text.clone(), None)
    } else {
        let mut block = serde_json::to_value(content).ok();
        if let Some(block) = block.as_mut() {
            strip_non_render_fields(block);
        }
        (
            String::new(),
            block.map(|block| {
                bound_render_metadata(
                    serde_json::json!({ "contentBlocks": [block] }),
                    "content_block",
                )
            }),
        )
    }
}

pub(super) fn project_render_updates(
    session_id: String,
    kind: RenderUpdateKind,
    text: String,
    metadata: Option<serde_json::Value>,
) -> Vec<RenderUpdate> {
    if text.len() <= RENDER_TEXT_CHUNK_MAX_BYTES {
        return vec![RenderUpdate {
            session_id,
            kind,
            text,
            metadata,
        }];
    }
    let mut updates = Vec::new();
    let mut offset = 0_usize;
    while offset < text.len() {
        let mut end = offset
            .saturating_add(RENDER_TEXT_CHUNK_MAX_BYTES)
            .min(text.len());
        while !text.is_char_boundary(end) {
            end = end.saturating_sub(1);
        }
        updates.push(RenderUpdate {
            session_id: session_id.clone(),
            kind,
            text: text[offset..end].to_string(),
            metadata: if offset == 0 { metadata.clone() } else { None },
        });
        offset = end;
    }
    updates
}

pub(super) fn render_metadata_bytes(metadata: Option<&serde_json::Value>) -> usize {
    metadata
        .and_then(|value| serde_json::to_vec(value).ok())
        .map_or(0, |value| value.len())
}

fn bound_render_metadata(value: serde_json::Value, resource: &str) -> serde_json::Value {
    let encoded_bytes = serde_json::to_vec(&value).map_or(usize::MAX, |encoded| encoded.len());
    if encoded_bytes <= RENDER_METADATA_MAX_BYTES {
        value
    } else {
        serde_json::json!({
            "type": "omitted",
            "reason": "input_limit",
            "resource": resource,
            "limit": RENDER_METADATA_MAX_BYTES,
            "observedAtLeast": encoded_bytes,
        })
    }
}

pub(super) fn project_tool_render_metadata<T: serde::Serialize>(
    value: T,
) -> Result<Option<serde_json::Value>, String> {
    const TOOL_RENDER_FIELDS: [&str; 8] = [
        "toolCallId",
        "title",
        "kind",
        "status",
        "content",
        "locations",
        "rawInput",
        "rawOutput",
    ];
    let mut value = serde_json::to_value(value)
        .map_err(|error| format!("tool call metadata could not be serialized: {error}"))?;
    strip_non_render_fields(&mut value);
    let Some(fields) = value.as_object_mut() else {
        return Ok(None);
    };
    fields.retain(|key, _| TOOL_RENDER_FIELDS.contains(&key.as_str()));
    if let Some(tool_call_id) = fields.get("toolCallId").and_then(serde_json::Value::as_str) {
        let tool_call_id =
            bounded_protocol_text(tool_call_id, "tool call id", SESSION_ID_MAX_BYTES, false)?;
        fields.insert(
            "toolCallId".to_string(),
            serde_json::Value::String(tool_call_id),
        );
    }
    bound_render_field(fields, "title", RENDER_TITLE_MAX_BYTES);
    bound_render_field(fields, "rawInput", RENDER_TOOL_DETAIL_MAX_BYTES);
    bound_render_field(fields, "rawOutput", RENDER_TOOL_DETAIL_MAX_BYTES);
    bound_render_field(fields, "locations", RENDER_TOOL_DETAIL_MAX_BYTES);
    bound_render_field(fields, "content", RENDER_TOOL_CONTENT_MAX_BYTES);
    for field in ["rawOutput", "content", "rawInput", "locations"] {
        if serde_json::to_vec(&value).map_or(usize::MAX, |encoded| encoded.len())
            <= RENDER_METADATA_MAX_BYTES
        {
            break;
        }
        let Some(fields) = value.as_object_mut() else {
            break;
        };
        if fields.contains_key(field) {
            fields.insert(
                field.to_string(),
                serde_json::json!({
                    "type": "omitted",
                    "reason": "aggregate_input_limit",
                    "resource": format!("tool_{field}"),
                    "limit": RENDER_METADATA_MAX_BYTES,
                }),
            );
        }
    }
    if serde_json::to_vec(&value).map_or(usize::MAX, |encoded| encoded.len())
        > RENDER_METADATA_MAX_BYTES
    {
        return Err(format!(
            "tool call identity metadata exceeds {RENDER_METADATA_MAX_BYTES} bytes"
        ));
    }
    Ok(Some(value))
}

fn bound_render_field(
    fields: &mut serde_json::Map<String, serde_json::Value>,
    field: &str,
    limit: usize,
) {
    let Some(value) = fields.get(field) else {
        return;
    };
    let encoded_bytes = serde_json::to_vec(value).map_or(usize::MAX, |encoded| encoded.len());
    if encoded_bytes <= limit {
        return;
    }
    fields.insert(
        field.to_string(),
        serde_json::json!({
            "type": "omitted",
            "reason": "input_limit",
            "resource": format!("tool_{field}"),
            "limit": limit,
            "observedAtLeast": encoded_bytes,
        }),
    );
}

pub(super) fn strip_non_render_fields(value: &mut serde_json::Value) {
    match value {
        serde_json::Value::Object(fields) => {
            fields.remove("_meta");
            fields.remove("annotations");
            for value in fields.values_mut() {
                strip_non_render_fields(value);
            }
        }
        serde_json::Value::Array(values) => {
            for value in values {
                strip_non_render_fields(value);
            }
        }
        _ => {}
    }
}
