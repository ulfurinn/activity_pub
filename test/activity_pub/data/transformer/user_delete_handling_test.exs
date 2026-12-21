# Copyright © 2017-2023 Bonfire, Akkoma, and Pleroma Authors
# SPDX-License-Identifier: AGPL-3.0-only

defmodule ActivityPub.Federator.Transformer.UserDeleteHandlingTest do
  use ActivityPub.DataCase, async: false
  use Oban.Testing, repo: repo()

  alias ActivityPub.Object

  alias ActivityPub.Federator.Transformer
  alias ActivityPub.Test.HttpRequestMock
  alias ActivityPub.Tests.ObanHelpers

  import ActivityPub.Factory

  setup_all do
    Tesla.Mock.mock_global(fn
      %{url: "https://mastodon.local/users/deleted"} ->
        %Tesla.Env{status: 404, body: ""}

      # what Mastodon serves for a deleted account
      %{url: "https://mastodon.local/users/gone"} ->
        %Tesla.Env{status: 410, body: ~s({"error":"Gone"})}

      %{url: "https://mastodon.local/users/tombstoned"} ->
        %Tesla.Env{
          status: 200,
          body: """
          {"type": "Tombstone", "id": "https://mastodon.local/users/tombstoned"}
          """
        }

      env ->
        HttpRequestMock.request(env)
    end)

    :ok
  end

  test "delete user works for incoming user deletes where the remote actor 404s" do
    _actor =
      %{data: %{"id" => ap_id}} =
      insert(:actor, %{
        ap_id: "https://mastodon.local/users/deleted"
      })
      |> cached_or_handle()

    data =
      file("fixtures/mastodon/mastodon-delete-user.json")
      |> Jason.decode!()

    {:ok, _} = Transformer.handle_incoming(data)
    ObanHelpers.perform_all()

    refute Object.get_cached!(ap_id: ap_id)
  end

  test "delete user works for incoming user deletes where the remote actor is 410 Gone" do
    # as in production: the 410 is cached as a fetch error, over the copy of the actor we hold
    Process.put(:activity_pub_enable_cache, true)
    on_exit(fn -> ActivityPub.Utils.cache_clear() end)

    actor =
      %{data: %{"id" => ap_id}} =
      insert(:actor, %{ap_id: "https://mastodon.local/users/gone"})

    _actor = cached_or_handle(actor)

    data =
      file("fixtures/mastodon/mastodon-delete-user.json")
      |> Jason.decode!()
      |> Map.put("object", ap_id)

    {:ok, _} = Transformer.handle_incoming(data)
    ObanHelpers.perform_all()

    refute Object.get_cached!(ap_id: ap_id)
  end

  test "delete user works for incoming user deletes where the remote actor has a Tombstone" do
    actor =
      %{data: %{"id" => ap_id}} =
      insert(:actor, %{
        ap_id: "https://mastodon.local/users/tombstoned"
      })

    _actor =
      cached_or_handle(actor)
      |> debug("cached_or_handled")

    data =
      file("fixtures/mastodon/mastodon-delete-user.json")
      |> Jason.decode!()
      |> Map.put("object", ap_id)

    {:ok, _} = Transformer.handle_incoming(data)
    ObanHelpers.perform_all()

    refute Object.get_cached!(ap_id: ap_id)
  end

  test "delete user fails when actor still exists on origin instance" do
    actor =
      %{data: %{"id" => ap_id}} =
      insert(:actor, %{
        ap_id: "https://mastodon.local/users/admin"
      })

    _actor =
      cached_or_handle(actor)
      |> debug("cached_or_handled")

    data =
      file("fixtures/mastodon/mastodon-delete-user.json")
      |> Jason.decode!()
      |> Map.put("object", ap_id)

    assert {:error, _} = Transformer.handle_incoming(data)
    ObanHelpers.perform_all()

    assert Object.get_cached!(ap_id: ap_id)
  end

  test "delete user skips incoming user deletes that are unknown to our instance" do
    data =
      file("fixtures/mastodon/mastodon-delete-user.json")
      |> Jason.decode!()

    refute match?({:ok, %{}}, Transformer.handle_incoming(data))
  end

  test "delete user fails for incoming user deletes with spoofed origin" do
    ap_id = ap_id(actor(local: false))

    data =
      file("fixtures/mastodon/mastodon-delete-user.json")
      |> Jason.decode!()
      |> Map.put("object", ap_id)

    assert match?({:error, _}, Transformer.handle_incoming(data))
  end
end
