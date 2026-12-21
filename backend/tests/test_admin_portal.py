import base64
import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from fastapi import FastAPI
from fastapi.testclient import TestClient

from app import admin_portal


class AdminPortalTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp_dir = tempfile.TemporaryDirectory()
        self.database_path = admin_portal.DATABASE_PATH
        admin_portal.DATABASE_PATH = Path(self.temp_dir.name) / "admin.sqlite3"
        self.environment = patch.dict(
            os.environ,
            {
                "ADMIN_BOOTSTRAP_EMAIL": "admin@example.test",
                "ADMIN_BOOTSTRAP_PASSWORD": "A-strong-admin-password-2026",
            },
        )
        self.environment.start()
        admin_portal.initialize_admin_database()
        app = FastAPI()
        app.include_router(admin_portal.router)
        self.client = TestClient(app)

    def tearDown(self) -> None:
        self.client.close()
        admin_portal.DATABASE_PATH = self.database_path
        self.environment.stop()
        self.temp_dir.cleanup()

    def _admin_login(self) -> None:
        response = self.client.post(
            "/api/admin/login",
            json={
                "email": "admin@example.test",
                "password": "A-strong-admin-password-2026",
            },
        )
        self.assertEqual(response.status_code, 200, response.text)

    def test_admin_routes_require_admin_authentication(self) -> None:
        response = self.client.get("/api/admin/dashboard")
        self.assertEqual(response.status_code, 401)

    def test_admin_login_background_is_available_before_authentication(self) -> None:
        response = self.client.get("/admin/login-background.webp")
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.headers["content-type"], "image/webp")
        self.assertTrue(response.content.startswith(b"RIFF"))
        self.assertIn(b"WEBP", response.content[:16])

    def test_mobile_user_cannot_access_admin_api(self) -> None:
        registered = self.client.post(
            "/api/mobile/auth/sync",
            json={
                "email": "normal@example.test",
                "password": "local-password",
                "name": "Normal User",
                "registered_at": "2026-11-02T10:00:00Z",
            },
        )
        self.assertEqual(registered.status_code, 200, registered.text)
        response = self.client.get(
            "/api/admin/dashboard",
            headers={"Authorization": f"Bearer {registered.json()['access_token']}"},
        )
        self.assertEqual(response.status_code, 401)

    def test_user_listing_sync_moderation_and_audit(self) -> None:
        self._admin_login()
        registered = self.client.post(
            "/api/mobile/auth/sync",
            json={
                "email": "farmer@example.test",
                "password": "local-password",
                "name": "Actual Farmer",
                "phone": "555-0100",
                "registered_at": "2026-11-02T10:00:00Z",
            },
        )
        self.assertEqual(registered.status_code, 200, registered.text)
        role_escalation = self.client.post(
            "/api/mobile/auth/sync",
            json={
                "email": "farmer@example.test",
                "password": "local-password",
                "name": "Actual Farmer",
                "role": "farmer",
                "registered_at": "2026-11-02T10:00:00Z",
            },
        )
        self.assertEqual(role_escalation.status_code, 422)
        headers = {
            "Authorization": f"Bearer {registered.json()['access_token']}"
        }
        farmer_sync = self.client.post(
            "/api/mobile/farmers/sync",
            json=[
                {
                    "id": "farmer-profile-1",
                    "name": "Actual Farmer",
                    "skills": ["Soil preparation", "Irrigation"],
                    "services": ["Field work"],
                    "experienceYears": 8,
                    "location": "Lahore",
                    "availability": True,
                    "description": "Experienced local farmer",
                    "profileImage": "",
                    "phone": "555-0100",
                    "whatsapp": "555-0100",
                    "address": "Farm Road",
                }
            ],
            headers=headers,
        )
        self.assertEqual(farmer_sync.status_code, 200, farmer_sync.text)
        self.assertEqual(farmer_sync.json()["total_farmers"], 1)
        farmer_profile = self.client.get(
            "/api/admin/community/farmers?search=Irrigation"
        ).json()["items"][0]
        self.assertEqual(farmer_profile["name"], "Actual Farmer")
        self.assertEqual(farmer_profile["experience_years"], 8)
        self.assertEqual(farmer_profile["skills"], ["Soil preparation", "Irrigation"])
        self.assertEqual(farmer_profile["email"], "farmer@example.test")
        listing = {
            "id": "offer-1",
            "title": "Wheat acreage",
            "description": "Land listing details",
            "images": [],
            "location": "Lahore",
            "acreage": "5 acres",
            "soil_type": "Loam",
            "water_source": "Canal",
            "preferred_crop": "Wheat",
            "status": "Available",
            "created_at": "2026-12-01T10:00:00+00:00",
        }
        sync = self.client.post(
            "/api/mobile/listings/sync",
            json=[listing, {**listing, "id": "market_1"}],
            headers=headers,
        )
        self.assertEqual(sync.status_code, 200, sync.text)
        self.assertEqual(sync.json()["synced"], 1)

        dashboard = self.client.get("/api/admin/dashboard").json()
        self.assertEqual(dashboard["users"]["users"], 1)
        self.assertEqual(dashboard["users"]["farmers"], 1)
        listings = self.client.get("/api/admin/listings").json()
        self.assertEqual(listings["total"], 1)
        self.assertEqual(listings["items"][0]["owner_email"], "farmer@example.test")
        users = self.client.get("/api/admin/users").json()["items"]
        self.assertNotIn("password_hash", users[0])
        self.assertTrue(users[0]["registered_at"].startswith("2026-11-02"))
        self.assertEqual(users[0]["role"], "farmer")

        hidden = self.client.post(
            "/api/admin/listings/offer-1/moderation",
            json={"action": "hide", "note": "Misleading information"},
        )
        self.assertEqual(hidden.status_code, 200, hidden.text)
        self.assertEqual(
            self.client.get(
                "/api/mobile/listings/hidden", headers=headers
            ).json()["ids"],
            ["offer-1"],
        )

        user_id = self.client.get("/api/admin/users").json()["items"][0]["id"]
        suspended = self.client.post(
            f"/api/admin/users/{user_id}/status",
            json={"status": "suspended"},
        )
        self.assertEqual(suspended.status_code, 200, suspended.text)
        self.assertEqual(
            self.client.get("/api/mobile/session", headers=headers).status_code,
            401,
        )
        self.assertEqual(
            self.client.get("/api/admin/audit-logs").json()["total"], 3
        )

    def test_password_change_requires_current_password(self) -> None:
        self._admin_login()
        denied = self.client.post(
            "/api/admin/password",
            json={
                "current_password": "wrong-password",
                "new_password": "A-new-strong-password-2026",
            },
        )
        self.assertEqual(denied.status_code, 401)
        changed = self.client.post(
            "/api/admin/password",
            json={
                "current_password": "A-strong-admin-password-2026",
                "new_password": "A-new-strong-password-2026",
            },
        )
        self.assertEqual(changed.status_code, 200, changed.text)
        self.client.post("/api/admin/logout")
        relogin = self.client.post(
            "/api/admin/login",
            json={
                "email": "admin@example.test",
                "password": "A-new-strong-password-2026",
            },
        )
        self.assertEqual(relogin.status_code, 200, relogin.text)

    def test_csv_export_escapes_spreadsheet_formulas(self) -> None:
        self.client.post(
            "/api/mobile/auth/sync",
            json={
                "email": "report@example.test",
                "password": "local-password",
                "name": "=1+1",
                "registered_at": "2026-11-02T10:00:00Z",
            },
        )
        self._admin_login()
        response = self.client.get("/api/admin/export.csv?report=users")
        self.assertEqual(response.status_code, 200)
        self.assertIn("'=1+1", response.text)

    def test_static_catalogs_exclude_health_analysis_fields(self) -> None:
        self._admin_login()
        plants = self.client.get("/api/admin/plants").json()
        self.assertTrue(plants["available"])
        self.assertGreater(plants["count"], 0)
        self.assertNotIn("health_supported", plants["items"][0])
        self.assertNotIn("health_label_prefix", plants["items"][0])
        categories = self.client.get("/api/admin/crops-trees").json()
        self.assertTrue(categories["crop_available"])
        self.assertTrue(categories["tree_available"])
        self.assertTrue(all("observations" in item for item in categories["crops"]))

    def test_user_soft_delete_and_restore(self) -> None:
        registered = self.client.post(
            "/api/mobile/auth/sync",
            json={
                "email": "remove@example.test",
                "password": "local-password",
                "name": "Remove Me",
                "registered_at": "2026-12-01T10:00:00Z",
            },
        )
        self.assertEqual(registered.status_code, 200, registered.text)
        token = registered.json()["access_token"]
        self._admin_login()
        user_id = self.client.get("/api/admin/users").json()["items"][0]["id"]
        removed = self.client.delete(f"/api/admin/users/{user_id}")
        self.assertEqual(removed.status_code, 200, removed.text)
        self.assertEqual(
            self.client.get("/api/mobile/session", headers={
                "Authorization": f"Bearer {token}"
            }).status_code,
            401,
        )
        deleted = self.client.get("/api/admin/users?status=deleted").json()
        self.assertEqual(deleted["total"], 1)
        restored = self.client.post(
            f"/api/admin/users/{user_id}/status", json={"status": "active"}
        )
        self.assertEqual(restored.status_code, 200, restored.text)
        self.assertEqual(
            self.client.get("/api/admin/users?status=active").json()["total"], 1
        )

    def test_settings_community_and_report_exports(self) -> None:
        registered = self.client.post(
            "/api/mobile/auth/sync",
            json={
                "email": "community@example.test",
                "password": "local-password",
                "name": "Community Member",
                "registered_at": "2026-12-01T10:00:00Z",
            },
        )
        self.assertEqual(registered.status_code, 200, registered.text)
        headers = {"Authorization": f"Bearer {registered.json()['access_token']}"}
        post_sync = self.client.post(
            "/api/mobile/community/posts/sync",
            json=[{
                "id": "post-1",
                "content": "Community garden tips",
                "created_at": "2026-12-01T10:00:00Z",
            }],
            headers=headers,
        )
        self.assertEqual(post_sync.status_code, 200, post_sync.text)
        with admin_portal._connect() as db:
            db.execute(
                "UPDATE users SET role = 'farmer' WHERE email = ?",
                ("community@example.test",),
            )
        comment_sync = self.client.post(
            "/api/mobile/community/comments/sync",
            json=[{
                "id": "comment-1",
                "post_id": "post-1",
                "content": "Helpful advice",
                "created_at": "2026-12-01T10:01:00Z",
            }],
            headers=headers,
        )
        self.assertEqual(comment_sync.status_code, 200, comment_sync.text)
        self._admin_login()
        settings = self.client.put(
            "/api/admin/settings",
            json={
                "platform_name": "BhagBani",
                "contact_email": "help@example.test",
                "contact_phone": "555-0100",
                "logo_url": "",
                "banner_url": "",
                "maintenance_mode": True,
            },
        )
        self.assertEqual(settings.status_code, 200, settings.text)
        self.assertTrue(self.client.get("/api/admin/settings").json()["maintenance_mode"])
        self.assertEqual(
            self.client.get("/api/admin/community/posts").json()["total"], 1
        )
        farmer_posts = self.client.get(
            "/api/admin/community/posts?role=farmer"
        ).json()
        self.assertEqual(farmer_posts["total"], 1)
        self.assertEqual(farmer_posts["items"][0]["author_role"], "farmer")
        self.assertEqual(farmer_posts["items"][0]["post_type"], "Farmer post")
        self.assertEqual(farmer_posts["items"][0]["status"], "Active")
        self.assertEqual(farmer_posts["items"][0]["images"], [])
        self.assertEqual(
            self.client.get("/api/admin/community/comments").json()["total"], 1
        )
        created_crop = self.client.post(
            "/api/admin/managed-recommendations",
            json={"kind": "crop", "name": "Admin Crop", "data": {"season": "Spring"}},
        )
        self.assertEqual(created_crop.status_code, 200, created_crop.text)
        crop_id = created_crop.json()["id"]
        updated_crop = self.client.put(
            f"/api/admin/managed-recommendations/{crop_id}",
            json={"kind": "crop", "name": "Updated Crop", "data": {"season": "Summer"}},
        )
        self.assertEqual(updated_crop.status_code, 200, updated_crop.text)
        self.assertEqual(
            self.client.get("/api/admin/crops-trees?search=Updated%20Crop")
            .json()["crops"][0]["name"],
            "Updated Crop",
        )
        deleted_crop = self.client.delete(
            f"/api/admin/managed-recommendations/{crop_id}"
        )
        self.assertEqual(deleted_crop.status_code, 200, deleted_crop.text)
        self.assertEqual(
            self.client.delete("/api/admin/community/comments/comment-1").status_code,
            200,
        )
        for file_format, content_type in (
            ("csv", "text/csv"),
            ("xlsx", "spreadsheetml"),
            ("pdf", "application/pdf"),
        ):
            exported = self.client.get(
                f"/api/admin/export?report=community&format={file_format}"
            )
            self.assertEqual(exported.status_code, 200, exported.text)
            self.assertIn(content_type, exported.headers["content-type"])
        self.assertEqual(self.client.get("/api/admin/dashboard").json()["reports"]["total"], 3)

    def test_feedback_lifecycle_and_admin_navigation(self) -> None:
        registered = self.client.post(
            "/api/mobile/auth/sync",
            json={
                "email": "feedback@example.test",
                "password": "local-password",
                "name": "Feedback User",
                "registered_at": "2026-12-01T10:00:00Z",
            },
        )
        self.assertEqual(registered.status_code, 200, registered.text)
        headers = {"Authorization": f"Bearer {registered.json()['access_token']}"}
        unauthorized = self.client.post(
            "/api/mobile/feedback",
            json={"rating": 5, "title": "Good", "message": "Helpful"},
        )
        self.assertEqual(unauthorized.status_code, 401)

        created = self.client.post(
            "/api/mobile/feedback",
            json={
                "rating": 4,
                "title": "Plant health",
                "message": "Plant health is useful; recommendations need work.",
                "image_data": "data:image/png;base64,"
                + base64.b64encode(b"image-bytes").decode("ascii"),
            },
            headers=headers,
        )
        self.assertEqual(created.status_code, 200, created.text)
        feedback_id = created.json()["id"]

        self._admin_login()
        page = self.client.get("/admin").text
        modules = page.split("const modules=[", 1)[1].split("];", 1)[0]
        self.assertIn("Community Management", modules)
        self.assertIn("Feedback & Reviews", modules)
        self.assertIn("System settings", page)
        self.assertIn("Notifications", page)
        self.assertIn("Preferences", page)
        self.assertIn("data-action=\"plant-order-status\"", page)
        community_view = page.split(
            "window.renderCommunity=async function", 1
        )[1].split("window.renderFeedback", 1)[0]
        self.assertIn("Land Listings", community_view)
        self.assertIn("Farmer Listings", community_view)
        self.assertNotIn("Community Posts", community_view)
        self.assertNotIn("Farmer Posts", community_view)
        user_view = page.split(
            "window.renderUsers=async function", 1
        )[1].split("window.renderNurseries", 1)[0]
        self.assertNotIn("userRole", user_view)
        self.assertNotIn("x.role", user_view)
        dashboard_view = page.split(
            "window.renderDashboard=async function", 1
        )[1].split("window.renderUsers", 1)[0]
        self.assertNotIn("d.roles", dashboard_view)
        self.assertNotIn("Role distribution", dashboard_view)
        for removed in (
            "Plant Recommendation Catalog",
            "Crop & Tree Management",
            "Crop & Tree Data",
            "Land Management",
        ):
            self.assertNotIn(removed, modules)

        result = self.client.get(
            "/api/admin/feedback?search=Plant%20health&status=Pending"
        ).json()
        self.assertEqual(result["total"], 1)
        self.assertEqual(result["items"][0]["email"], "feedback@example.test")
        self.assertEqual(result["items"][0]["rating"], 4)
        self.assertTrue(result["items"][0]["has_image"])
        image = self.client.get(f"/api/admin/feedback/{feedback_id}/image")
        self.assertEqual(image.status_code, 200)
        self.assertEqual(image.content, b"image-bytes")

        reviewed = self.client.put(
            f"/api/admin/feedback/{feedback_id}/status",
            json={"status": "Reviewed"},
        )
        self.assertEqual(reviewed.status_code, 200, reviewed.text)
        resolved = self.client.put(
            f"/api/admin/feedback/{feedback_id}/status",
            json={"status": "Resolved"},
        )
        self.assertEqual(resolved.status_code, 200, resolved.text)
        self.assertEqual(
            self.client.get("/api/admin/dashboard").json()["feedback"]["total"], 1
        )
        deleted = self.client.delete(f"/api/admin/feedback/{feedback_id}")
        self.assertEqual(deleted.status_code, 200, deleted.text)
        self.assertEqual(self.client.get("/api/admin/feedback").json()["total"], 0)

    def test_mobile_order_sync_persists_snapshot_and_admin_can_manage_status(self) -> None:
        registered = self.client.post(
            "/api/mobile/auth/sync",
            json={
                "email": "buyer@example.test",
                "password": "local-password",
                "name": "Mobile Buyer",
                "phone": "555-0123",
                "registered_at": "2026-12-01T10:00:00Z",
            },
        )
        self.assertEqual(registered.status_code, 200, registered.text)
        headers = {"Authorization": f"Bearer {registered.json()['access_token']}"}
        order = {
            "id": "offline-catalog-order",
            "buyerName": "Mobile Buyer",
            "buyerPhone": "555-0123",
            "nurseryId": "local-nursery-id",
            "nurseryName": "Local Nursery Snapshot",
            "plantId": "local-plant-id",
            "plantName": "Local Plant Snapshot",
            "plantImage": "https://example.test/plant.jpg",
            "quantity": 2,
            "totalPrice": 850,
            "paymentMethod": "Cash on Pickup",
            "status": "Pending",
            "pickupAddress": "Nursery pickup counter",
            "pickupNotes": "Call on arrival",
            "createdAt": "2026-12-01T11:00:00Z",
        }
        synced = self.client.post(
            "/api/mobile/orders/sync",
            json=[order],
            headers=headers,
        )
        self.assertEqual(synced.status_code, 200, synced.text)
        self.assertEqual(synced.json()["synced"], 1)

        self._admin_login()
        listed = self.client.get("/api/admin/plant-orders").json()
        self.assertEqual(listed["total"], 1)
        item = listed["items"][0]
        self.assertEqual(item["id"], order["id"])
        self.assertEqual(item["buyer_name"], "Mobile Buyer")
        self.assertEqual(item["buyer_email"], "buyer@example.test")
        self.assertEqual(item["nursery_name"], "Local Nursery Snapshot")
        self.assertEqual(item["plant_name"], "Local Plant Snapshot")
        self.assertEqual(item["quantity"], 2)

        updated = self.client.put(
            f"/api/admin/plant-orders/{order['id']}/status",
            json={"status": "Ready for Pickup"},
        )
        self.assertEqual(updated.status_code, 200, updated.text)
        self.assertEqual(
            self.client.get("/api/admin/plant-orders").json()["items"][0]["status"],
            "Ready for Pickup",
        )
        self.assertEqual(
            self.client.get("/api/mobile/orders/mine", headers=headers)
            .json()["items"][0]["status"],
            "Ready for Pickup",
        )
        invalid = self.client.put(
            f"/api/admin/plant-orders/{order['id']}/status",
            json={"status": "Shipped"},
        )
        self.assertEqual(invalid.status_code, 422)

    def test_nursery_approval_controls_plant_visibility_and_pickup_orders(self) -> None:
        registered = self.client.post(
            "/api/mobile/auth/sync",
            json={
                "email": "nursery@example.test",
                "password": "local-password",
                "name": "Nursery Owner",
                "registered_at": "2026-12-01T10:00:00Z",
            },
        )
        self.assertEqual(registered.status_code, 200, registered.text)
        headers = {"Authorization": f"Bearer {registered.json()['access_token']}"}
        nursery = {
            "id": "nursery-1",
            "nurseryName": "Approved Garden",
            "ownerName": "Nursery Owner",
            "phone": "555-0101",
            "address": "Main Road",
            "city": "Lahore",
            "latitude": 31.5,
            "longitude": 74.3,
            "description": "Local plants",
            "openingHours": "9 AM - 5 PM",
            "image": "",
            "approvalStatus": "Approved",
            "rating": 4.5,
            "reviewsCount": 2,
            "createdAt": "2026-12-01T10:00:00Z",
        }
        sync = self.client.post(
            "/api/mobile/nurseries/sync", json=[nursery], headers=headers
        )
        self.assertEqual(sync.status_code, 200, sync.text)
        self.assertEqual(
            self.client.get(
                "/api/mobile/nursery/status", headers=headers
            ).json()["approval_status"],
            "Pending",
        )
        plant = {
            "id": "plant-approval-1",
            "nurseryId": "nursery-1",
            "nurseryName": "Approved Garden",
            "name": "Neem",
            "scientificName": "Azadirachta indica",
            "category": "Tree",
            "price": 500,
            "quantity": 3,
            "height": "2 ft",
            "description": "Healthy sapling",
            "images": [],
            "availability": True,
            "rating": 4.5,
            "createdAt": "2026-12-01T10:00:00Z",
        }
        sync = self.client.post(
            "/api/mobile/plants/sync", json=[plant], headers=headers
        )
        self.assertEqual(sync.status_code, 200, sync.text)
        marketplace = self.client.get(
            "/api/mobile/plants/marketplace", headers=headers
        )
        self.assertEqual(marketplace.status_code, 200)
        self.assertEqual(marketplace.json()["items"], [])

        self._admin_login()
        nursery_listing = self.client.get(
            "/api/admin/nurseries?status=Pending"
        ).json()
        self.assertEqual(nursery_listing["total"], 1)
        self.assertEqual(
            nursery_listing["items"][0]["nursery_name"], "Approved Garden"
        )
        approved = self.client.post(
            "/api/admin/nurseries/nursery-1/approval",
            json={"action": "approve", "note": ""},
        )
        self.assertEqual(approved.status_code, 200, approved.text)
        marketplace = self.client.get(
            "/api/mobile/plants/marketplace", headers=headers
        )
        self.assertEqual(len(marketplace.json()["items"]), 1)
        self.assertEqual(marketplace.json()["items"][0]["id"], "plant-approval-1")

        pickup = {
            "id": "pickup-order-1",
            "buyerName": "Nursery Owner",
            "buyerPhone": "555-0101",
            "nurseryId": "nursery-1",
            "nurseryName": "Approved Garden",
            "plantId": "plant-approval-1",
            "plantName": "Neem",
            "plantImage": "",
            "quantity": 1,
            "totalPrice": 500,
            "paymentMethod": "Cash on Pickup",
            "status": "Pending",
            "pickupAddress": "Main Road",
            "pickupNotes": "Call before pickup",
            "createdAt": "2026-12-01T11:00:00Z",
        }
        pickup_sync = self.client.post(
            "/api/mobile/orders/sync", json=[pickup], headers=headers
        )
        self.assertEqual(pickup_sync.status_code, 200, pickup_sync.text)
        accepted = self.client.post(
            "/api/mobile/orders/pickup-order-1/status",
            json={"status": "Accepted"},
            headers=headers,
        )
        self.assertEqual(accepted.status_code, 200, accepted.text)
        self.assertEqual(
            self.client.post(
                "/api/mobile/orders/pickup-order-1/status",
                json={"status": "Completed"},
                headers=headers,
            ).status_code,
            409,
        )
        repeated_sync = self.client.post(
            "/api/mobile/orders/sync",
            json=[{**pickup, "status": "Completed"}],
            headers=headers,
        )
        self.assertEqual(repeated_sync.status_code, 200, repeated_sync.text)
        self.assertEqual(
            self.client.get("/api/admin/plant-orders").json()["items"][0]["status"],
            "Accepted",
        )
        self.assertEqual(
            self.client.get("/api/mobile/orders/nursery", headers=headers)
            .json()["items"][0]["status"],
            "Accepted",
        )
        self.assertEqual(
            self.client.get("/api/mobile/orders/mine", headers=headers)
            .json()["items"][0]["status"],
            "Accepted",
        )
        ready = self.client.post(
            "/api/mobile/orders/pickup-order-1/status",
            json={"status": "Ready for Pickup"},
            headers=headers,
        )
        self.assertEqual(ready.status_code, 200, ready.text)
        completed = self.client.post(
            "/api/mobile/orders/pickup-order-1/status",
            json={"status": "Completed"},
            headers=headers,
        )
        self.assertEqual(completed.status_code, 200, completed.text)
        online = {**pickup, "id": "online-order", "paymentMethod": "Card"}
        denied = self.client.post(
            "/api/mobile/orders/sync", json=[online], headers=headers
        )
        self.assertEqual(denied.status_code, 422)
        orders = self.client.get("/api/admin/plant-orders").json()
        self.assertEqual(orders["total"], 1)
        dashboard = self.client.get("/api/admin/dashboard").json()
        self.assertEqual(dashboard["nurseries"]["approved"], 1)
        self.assertEqual(dashboard["plants"]["total"], 1)
        self.assertEqual(dashboard["orders"]["active"], 0)
        self.assertEqual(dashboard["orders"]["completed"], 1)
        removed_plant = self.client.delete(
            "/api/admin/nursery-plants/plant-approval-1?note=Inappropriate%20listing"
        )
        self.assertEqual(removed_plant.status_code, 200, removed_plant.text)
        self.assertEqual(
            self.client.get(
                "/api/mobile/plants/marketplace", headers=headers
            ).json()["items"],
            [],
        )


if __name__ == "__main__":
    unittest.main()
