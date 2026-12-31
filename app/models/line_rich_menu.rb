# リッチメニュー（SPEC 4.2.5・11.4）: トーク画面の下部に出す 4 ボタンの定義と、チャネルへの適用。
# 適用は rake タスク（line:rich_menu:apply）から手動で行う。Webhook の同期処理からは呼ばない
module LineRichMenu
  class Error < StandardError; end

  # 管理用の名前（利用者には見えない）。apply! はこの名前のメニューだけを作り直す
  NAME = "workout-tracker-main"
  CHAT_BAR_TEXT = "メニュー"

  # 画像は横 4 分割・2500×843px（LINE の小さいサイズ）。差し替えるときは同じ大きさ・1MB 以下の PNG にする
  WIDTH = 2500
  HEIGHT = 843
  IMAGE_PATH = Rails.root.join("lib/assets/line_rich_menu.png")

  module_function

  # メニューの定義。テキストを送るボタンの text は LineCommand のコマンド名と一致させる（Bot がコマンドとして応答する）。
  # 「グラフを見る」は URL を開くだけなので、URL はメニューの作成時に固定される
  def request(dashboard_url:)
    actions = [
      Line::Bot::V2::MessagingApi::MessageAction.new(label: "記録の書き方", text: "記録の書き方"),
      Line::Bot::V2::MessagingApi::MessageAction.new(label: "今日の記録", text: "今日"),
      Line::Bot::V2::MessagingApi::URIAction.new(label: "グラフを見る", uri: dashboard_url),
      Line::Bot::V2::MessagingApi::MessageAction.new(label: "ヘルプ", text: "ヘルプ")
    ]
    column_width = WIDTH / actions.size
    areas = actions.each_with_index.map do |action, index|
      bounds = Line::Bot::V2::MessagingApi::RichMenuBounds.new(x: column_width * index, y: 0, width: column_width, height: HEIGHT)
      Line::Bot::V2::MessagingApi::RichMenuArea.new(bounds: bounds, action: action)
    end

    Line::Bot::V2::MessagingApi::RichMenuRequest.new(
      size: Line::Bot::V2::MessagingApi::RichMenuSize.new(width: WIDTH, height: HEIGHT),
      selected: true, name: NAME, chat_bar_text: CHAT_BAR_TEXT, areas: areas
    )
  end

  # メニューを作成 → 画像をアップロード → 全ユーザーの既定に設定し、最後に同じ名前の古いメニューを削除する。
  # 作成したメニューの ID を返す。何度実行してもよい（URL や画像を変えたときは再実行する）。
  # 古いメニューの削除を最後にするのは、途中で失敗しても表示中のメニューを失わないため。
  # 途中で失敗して残った作りかけのメニューは、次に成功した実行が同じ名前として削除する
  def apply!(dashboard_url:)
    raise Error, "dashboard_url must be an https URL" unless https_url?(dashboard_url)

    previous_ids = existing_menu_ids
    rich_menu_id = call!("create") { LineBot.client.create_rich_menu_with_http_info(rich_menu_request: request(dashboard_url: dashboard_url)) }.rich_menu_id
    File.open(IMAGE_PATH, "rb") do |image|
      call!("upload image") { LineBot.blob_client.set_rich_menu_image_with_http_info(rich_menu_id: rich_menu_id, body: image) }
    end
    call!("set default") { LineBot.client.set_default_rich_menu_with_http_info(rich_menu_id: rich_menu_id) }
    previous_ids.each { |id| call!("delete") { LineBot.client.delete_rich_menu_with_http_info(rich_menu_id: id) } }

    rich_menu_id
  end

  def existing_menu_ids
    list = call!("list") { LineBot.client.get_rich_menu_list_with_http_info }
    list.richmenus.select { |menu| menu.name == NAME }.map(&:rich_menu_id)
  end

  # SDK は 2xx 以外でも例外を投げず [body, status, headers] を返す。200 以外は LINE の応答を添えて失敗にする
  def call!(step)
    body, status, = yield
    raise Error, "LINE rich menu #{step} failed: status=#{status} body=#{body}" unless status == 200

    body
  end

  def https_url?(url)
    URI.parse(url.to_s).is_a?(URI::HTTPS)
  rescue URI::InvalidURIError
    false
  end
end
