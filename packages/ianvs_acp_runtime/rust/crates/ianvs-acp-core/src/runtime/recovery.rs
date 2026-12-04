use crate::{AgentLaunchConfig, PersistedSession, SqliteSessionStore, WorkspaceScope};
use std::collections::{HashMap, HashSet};

pub(super) struct SessionRecoveryRegistry {
    persistence_identity: String,
    active: HashMap<String, PersistedSession>,
    store: Option<SqliteSessionStore>,
}

impl SessionRecoveryRegistry {
    pub(super) fn open(config: &AgentLaunchConfig) -> Result<Self, String> {
        let mut store = config
            .session_store_path
            .as_deref()
            .map(|path| {
                let defaults = crate::SqliteStoragePolicy::default();
                let policy = crate::SqliteStoragePolicy::new(
                    config
                        .session_store_max_bytes
                        .unwrap_or(defaults.max_bytes()),
                    config
                        .session_store_retention_days
                        .unwrap_or(defaults.retention_days()),
                )
                .map_err(std::string::ToString::to_string)?;
                SqliteSessionStore::open_with_policy(path, policy)
                    .map_err(|error| error.to_string())
            })
            .transpose()?;
        let persistence_identity = config
            .persistence_identity
            .clone()
            .unwrap_or_else(|| config.agent_name.clone());
        if let Some(store) = store.as_mut() {
            let mut migrated_names = HashSet::new();
            for prior_name in
                std::iter::once(&config.agent_name).chain(config.persistence_aliases.iter())
            {
                if migrated_names.insert(prior_name.as_str()) {
                    store
                        .migrate_agent_identity(prior_name, &persistence_identity)
                        .map_err(|error| error.to_string())?;
                }
            }
        }
        let active = store
            .as_mut()
            .map(|store| store.load_active(&persistence_identity))
            .transpose()
            .map_err(|error| error.to_string())?
            .unwrap_or_default()
            .into_iter()
            .map(|session| (session.session_id.clone(), session))
            .collect();
        Ok(Self {
            persistence_identity,
            active,
            store,
        })
    }

    pub(super) fn activate(
        &mut self,
        session_id: &str,
        scope: &WorkspaceScope,
    ) -> Result<(), String> {
        let session = PersistedSession::from_scope(
            self.persistence_identity.clone(),
            session_id.to_string(),
            scope,
        );
        if let Some(store) = self.store.as_mut() {
            store.upsert(&session).map_err(|error| error.to_string())?;
        }
        self.active.insert(session_id.to_string(), session);
        Ok(())
    }

    pub(super) fn remove(&mut self, session_id: &str) -> Result<(), String> {
        let store_result = if let Some(store) = self.store.as_mut() {
            store
                .remove(&self.persistence_identity, session_id)
                .map_err(|error| error.to_string())
        } else {
            Ok(())
        };
        self.active.remove(session_id);
        store_result
    }

    pub(super) fn touch(&mut self, session_id: &str) -> Result<(), String> {
        if let Some(store) = self.store.as_mut() {
            store
                .touch(&self.persistence_identity, session_id)
                .map_err(|error| error.to_string())?;
        }
        Ok(())
    }

    pub(super) fn sessions(&self) -> Vec<PersistedSession> {
        let mut sessions = self.active.values().cloned().collect::<Vec<_>>();
        sessions.sort_by(|left, right| left.session_id.cmp(&right.session_id));
        sessions
    }
}
