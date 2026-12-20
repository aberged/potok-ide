defmodule PotokIdeWeb.AttachmentControllerTest do
  use PotokIdeWeb.ConnCase, async: true

  import PotokIde.AccountsFixtures

  alias PotokIde.Accounts
  alias PotokIde.Social
  alias PotokIde.Social.Value
  alias PotokIde.Storage
  alias PotokIdeWeb.AppFileToken
  alias PotokIdeWeb.PostTemplates.Picture

  setup do
    {owner_account, owner} = account_with_profile!("dl-owner")
    {outsider_account, _outsider} = account_with_profile!("dl-outsider")

    {:ok, group} =
      Social.create_group(owner, Social.get_root_group!(), %{
        "name" => "dl-group",
        "description" => "",
        "description_format" => :markdown,
        "is_public" => true
      })

    {:ok, %Value{attachments: [document, image, video, audio]}} =
      Social.create_value(owner, group, %{"content" => "files"}, [
        stored_file!(group, "Plan <b>.html", "text/html", "<script>alert(1)</script>"),
        stored_file!(group, "photo.png", "image/png", "png-bytes"),
        stored_file!(group, "clip.mp4", "video/mp4", "0123456789"),
        stored_file!(group, "song.mp3", "audio/mpeg", "mp3-bytes")
      ])

    %{
      owner_account: owner_account,
      owner: owner,
      group: group,
      outsider_account: outsider_account,
      document: document,
      image: image,
      video: video,
      audio: audio
    }
  end

  test "a member downloads a file as an attachment that cannot run", %{
    conn: conn,
    owner_account: account,
    document: document
  } do
    conn = conn |> log_in_account(account) |> get(~p"/files/#{document.id}")

    assert response(conn, 200) == "<script>alert(1)</script>"
    assert [disposition] = get_resp_header(conn, "content-disposition")
    assert disposition =~ ~s(attachment; filename="Plan <b>.html")
    assert get_resp_header(conn, "content-security-policy") == ["default-src 'none'; sandbox"]
    assert get_resp_header(conn, "x-content-type-options") == ["nosniff"]
    assert get_resp_header(conn, "cache-control") == ["private, max-age=3600"]
  end

  test "images are shown in place", %{conn: conn, owner_account: account, image: image} do
    conn = conn |> log_in_account(account) |> get(~p"/files/#{image.id}")

    assert response(conn, 200) == "png-bytes"
    assert response_content_type(conn, :png)
    assert [~s(inline; filename="photo.png") <> _] = get_resp_header(conn, "content-disposition")
  end

  test "audio and video play in place", %{
    conn: conn,
    owner_account: account,
    video: video,
    audio: audio
  } do
    for {file, name} <- [{video, "clip.mp4"}, {audio, "song.mp3"}] do
      conn = conn |> log_in_account(account) |> get(~p"/files/#{file.id}")

      assert response(conn, 200)
      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert String.starts_with?(disposition, ~s(inline; filename="#{name}"))
      assert get_resp_header(conn, "accept-ranges") == ["bytes"]
      assert get_resp_header(conn, "x-content-type-options") == ["nosniff"]
    end
  end

  test "?download=1 downloads a file that is otherwise shown in place", %{
    conn: conn,
    owner_account: account,
    image: image
  } do
    conn = conn |> log_in_account(account) |> get(~p"/files/#{image.id}?download=1")

    assert response(conn, 200) == "png-bytes"

    assert [~s(attachment; filename="photo.png") <> _] =
             get_resp_header(conn, "content-disposition")
  end

  describe "byte ranges" do
    setup %{conn: conn, owner_account: account} do
      %{conn: log_in_account(conn, account)}
    end

    test "a range is sent as partial content", %{conn: conn, video: video} do
      conn = conn |> put_req_header("range", "bytes=2-5") |> get(~p"/files/#{video.id}")

      assert response(conn, 206) == "2345"
      assert get_resp_header(conn, "content-range") == ["bytes 2-5/10"]
      assert get_resp_header(conn, "content-type") == ["video/mp4"]
    end

    test "open and suffix ranges stop at the end of the file", %{conn: conn, video: video} do
      for {range, body, content_range} <- [
            {"bytes=7-", "789", "bytes 7-9/10"},
            {"bytes=8-100", "89", "bytes 8-9/10"},
            {"bytes=-4", "6789", "bytes 6-9/10"},
            {"bytes=-50", "0123456789", "bytes 0-9/10"}
          ] do
        conn = conn |> put_req_header("range", range) |> get(~p"/files/#{video.id}")

        assert response(conn, 206) == body
        assert get_resp_header(conn, "content-range") == [content_range]
      end
    end

    test "a range past the end is refused", %{conn: conn, video: video} do
      conn = conn |> put_req_header("range", "bytes=10-") |> get(~p"/files/#{video.id}")

      assert response(conn, 416) == ""
      assert get_resp_header(conn, "content-range") == ["bytes */10"]
    end

    test "other range headers get the whole file", %{conn: conn, video: video} do
      for range <- ["bytes=0-1,4-5", "bytes=5-2", "items=0-1", "bytes=x-"] do
        conn = conn |> put_req_header("range", range) |> get(~p"/files/#{video.id}")

        assert response(conn, 200) == "0123456789"
      end
    end
  end

  test "someone outside the group gets a 404, even for a public group", %{
    conn: conn,
    outsider_account: account,
    document: document
  } do
    conn = conn |> log_in_account(account) |> get(~p"/files/#{document.id}")

    assert response(conn, 404)
  end

  test "unknown ids are a 404", %{conn: conn, owner_account: account} do
    assert conn |> log_in_account(account) |> get(~p"/files/0") |> response(404)
    assert build_conn() |> log_in_account(account) |> get("/files/abc") |> response(404)
  end

  test "logged-out visitors are sent to the login page", %{conn: conn, document: document} do
    conn = get(conn, ~p"/files/#{document.id}")

    assert redirected_to(conn) == ~p"/accounts/log-in"
  end

  defp account_with_profile!(username) do
    account = account_fixture()

    {:ok, profile} =
      Social.create_profile_for_account(account, %{
        username: username,
        profile_picture_url: nil,
        description: "",
        description_format: :markdown,
        sharing: :unique
      })

    {Accounts.get_account!(account.id), profile}
  end

  describe "a picture in a description" do
    defp path(attachment), do: URI.parse(Picture.address(attachment)).path

    test "opens without a session, in place", %{conn: conn, image: image} do
      conn = get(conn, path(image))

      assert response(conn, 200) == "png-bytes"
      assert response_content_type(conn, :png)
      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ "inline"
      assert get_resp_header(conn, "x-content-type-options") == ["nosniff"]
    end

    test "?download=1 downloads a picture that is otherwise shown in place", %{
      conn: conn,
      image: image
    } do
      conn = get(conn, path(image) <> "?download=1")

      assert response(conn, 200) == "png-bytes"
      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ ~s(attachment; filename="photo.png")
    end

    test "has a full address, which FeedCreator keeps", %{image: image} do
      assert "http" <> _rest = Picture.address(image)
    end

    test "needs the address as it was signed", %{conn: conn, image: image} do
      assert conn |> get(path(image) <> "x") |> response(404)
      assert conn |> get(~p"/pictures/#{image.id}") |> response(404)
    end

    test "is no way to any other file", %{conn: conn, document: document, audio: audio} do
      assert conn |> get(path(document)) |> response(404)
      assert conn |> get(path(audio)) |> response(404)
    end

    test "downloads a document an app keeps", %{conn: conn, owner: owner, group: group} do
      {:ok, %Value{attachments: [pdf]}} =
        Social.create_value(owner, group, %{"content" => "minutes"}, [
          stored_file!(group, "Zapisnik.pdf", "application/pdf", "%PDF-1.4")
        ])

      conn = get(conn, path(pdf))

      assert response(conn, 200) == "%PDF-1.4"
      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ ~s(attachment; filename="Zapisnik.pdf")
      assert get_resp_header(conn, "x-content-type-options") == ["nosniff"]
    end

    test "opens a video too, in parts as a player asks", %{conn: conn, video: video} do
      conn = get(conn, path(video))
      assert conn.status == 200
      assert get_resp_header(conn, "accept-ranges") == ["bytes"]

      ranged = build_conn() |> put_req_header("range", "bytes=0-1") |> get(path(video))
      assert ranged.status == 206
    end

    test "a logged-in viewer without access cannot open a private picture", %{
      conn: conn,
      owner: owner,
      owner_account: owner_account,
      outsider_account: outsider_account
    } do
      {:ok, private_group} =
        Social.create_group(owner, Social.get_root_group!(), %{
          "name" => "private-pictures",
          "description" => "",
          "description_format" => :markdown,
          "is_public" => false
        })

      {:ok, %Value{attachments: [image]}} =
        Social.create_value(owner, private_group, %{"content" => "private"}, [
          stored_file!(private_group, "private.png", "image/png", "png-bytes")
        ])

      picture = path(image)

      assert conn |> log_in_account(owner_account) |> get(picture) |> response(200) ==
               "png-bytes"

      assert conn |> log_in_account(outsider_account) |> get(picture) |> response(404)
    end

    test "a signed-in outsider still sees a public group's picture", %{
      conn: conn,
      outsider_account: outsider_account,
      image: image
    } do
      assert conn |> log_in_account(outsider_account) |> get(path(image)) |> response(200)
    end

    test "is gone with its message", %{conn: conn, image: image} do
      picture = path(image)
      value = Social.get_value_for_display(image.value_id)

      assert conn |> get(picture) |> response(200)

      {:ok, _deleted} = Social.delete_value(value.creator, value)

      assert conn |> get(picture) |> response(404)
    end
  end

  describe "a file shown in an app's frame" do
    defp app_path(attachment), do: URI.parse(AppFileToken.address(attachment)).path

    test "opens by its fresh address, with no session", %{
      conn: conn,
      image: image,
      document: document
    } do
      assert conn |> get(app_path(image)) |> response(200) == "png-bytes"

      # Anything that could run as a page downloads instead.
      conn = get(build_conn(), app_path(document))
      assert response(conn, 200)
      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ "attachment"
    end

    test "needs the address as it was signed", %{conn: conn, image: image} do
      assert conn |> get(app_path(image) <> "x") |> response(404)
      assert conn |> get(~p"/app_files/#{image.id}") |> response(404)
    end
  end

  defp stored_file!(group, name, content_type, content) do
    key = Storage.new_key(group.id)
    path = Path.join(System.tmp_dir!(), "potok-upload-#{System.unique_integer([:positive])}")
    File.write!(path, content)
    :ok = Storage.put_file(key, path)
    File.rm!(path)

    %{storage_key: key, filename: name, content_type: content_type, byte_size: byte_size(content)}
  end
end
