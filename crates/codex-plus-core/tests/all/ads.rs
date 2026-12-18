use super::bridge_routes::test_context;
use codex_plus_core::routes::handle_bridge_request;
use serde_json::json;

#[tokio::test]
async fn removed_ads_route_is_not_dispatched() {
    let result = handle_bridge_request(test_context(), "/ads", json!({})).await;
    assert_eq!(
        result,
        json!({
            "status": "failed",
            "session_id": "",
            "message": "Unknown bridge path"
        })
    );
}
