require "rails_helper"

# 11.4 リッチメニュー（SPEC 4.2.5）: 4 ボタンの定義と、チャネルへの適用（作成 → 画像 → 既定に設定 → 古いメニューの削除）。
# LINE API は LineBot のクライアントを差し替えてモックする
RSpec.describe LineRichMenu do
  let(:dashboard_url) { "https://app.example.jp/" }

  describe ".request" do
    subject(:request) { described_class.request(dashboard_url: dashboard_url) }

    it "横 4 分割のメニューで、領域が画像の全面を重なりなく覆う" do
      expect([ request.size.width, request.size.height ]).to eq [ 2500, 843 ]
      expect(request.name).to eq "workout-tracker-main"
      expect(request.chat_bar_text).to eq "メニュー"
      expect(request.selected).to be true

      bounds = request.areas.map { |area| [ area.bounds.x, area.bounds.y, area.bounds.width, area.bounds.height ] }
      expect(bounds).to eq [ [ 0, 0, 625, 843 ], [ 625, 0, 625, 843 ], [ 1250, 0, 625, 843 ], [ 1875, 0, 625, 843 ] ]
    end

    it "左から 記録の書き方 / 今日の記録 / グラフを見る / ヘルプ の順に動作を割り当てる" do
      record, today, graph, help = request.areas.map(&:action)

      expect([ record.type, record.label, record.text ]).to eq [ "message", "記録の書き方", "記録の書き方" ]
      expect([ today.type, today.label, today.text ]).to eq [ "message", "今日の記録", "今日" ]
      expect([ graph.type, graph.label, graph.uri ]).to eq [ "uri", "グラフを見る", dashboard_url ]
      expect([ help.type, help.label, help.text ]).to eq [ "message", "ヘルプ", "ヘルプ" ]
    end

    it "テキストを送るボタンは、どれも実在するコマンドに一致する" do
      commands = request.areas.map(&:action).select { |action| action.type == "message" }.map { |action| LineCommand.match(action.text) }

      expect(commands).to eq [ :record_guide, :today, :help ]
    end
  end

  describe "画像" do
    it "PNG で、メニューの大きさと一致し、LINE の上限 1MB 以下" do
      path = described_class::IMAGE_PATH

      expect(File.extname(path)).to eq ".png"
      expect(File.binread(path, 8)).to eq "\x89PNG\r\n\x1A\n".b
      expect(File.binread(path, 8, 16).unpack("N2")).to eq [ 2500, 843 ]
      expect(File.size(path)).to be <= 1.megabyte
    end
  end

  describe ".apply!" do
    let(:client) { instance_double(Line::Bot::V2::MessagingApi::ApiClient) }
    let(:blob_client) { instance_double(Line::Bot::V2::MessagingApi::ApiBlobClient) }
    let(:existing) { [] }

    def menu(id, name)
      Line::Bot::V2::MessagingApi::RichMenuResponse.new(
        rich_menu_id: id, name: name, size: { width: 2500, height: 843 }, selected: true, chat_bar_text: "メニュー", areas: []
      )
    end

    before do
      allow(LineBot).to receive(:client).and_return(client)
      allow(LineBot).to receive(:blob_client).and_return(blob_client)
      allow(client).to receive(:get_rich_menu_list_with_http_info)
        .and_return([ Line::Bot::V2::MessagingApi::RichMenuListResponse.new(richmenus: existing), 200, {} ])
      allow(client).to receive(:create_rich_menu_with_http_info)
        .and_return([ Line::Bot::V2::MessagingApi::RichMenuIdResponse.new(rich_menu_id: "richmenu-new"), 200, {} ])
      allow(blob_client).to receive(:set_rich_menu_image_with_http_info).and_return([ "{}", 200, {} ])
      allow(client).to receive(:set_default_rich_menu_with_http_info).and_return([ "{}", 200, {} ])
      allow(client).to receive(:delete_rich_menu_with_http_info).and_return([ "{}", 200, {} ])
    end

    it "作成 → 画像のアップロード → 既定に設定 の順に呼び、作成したメニューの ID を返す" do
      expect(described_class.apply!(dashboard_url: dashboard_url)).to eq "richmenu-new"

      expect(client).to have_received(:create_rich_menu_with_http_info).ordered do |rich_menu_request:|
        expect(rich_menu_request.areas.size).to eq 4
        expect(rich_menu_request.areas[2].action.uri).to eq dashboard_url
      end
      expect(blob_client).to have_received(:set_rich_menu_image_with_http_info).ordered do |rich_menu_id:, body:|
        expect(rich_menu_id).to eq "richmenu-new"
        expect(body).to be_a(File)
        expect(body.path).to eq described_class::IMAGE_PATH.to_s
      end
      expect(client).to have_received(:set_default_rich_menu_with_http_info).with(rich_menu_id: "richmenu-new").ordered
    end

    context "同じ名前の古いメニューと、別の名前のメニューがある場合" do
      let(:existing) { [ menu("richmenu-old", "workout-tracker-main"), menu("richmenu-other", "campaign") ] }

      it "既定に設定した後で同じ名前の古いメニューだけを削除し、別の名前のメニューには触れない" do
        described_class.apply!(dashboard_url: dashboard_url)

        expect(client).to have_received(:set_default_rich_menu_with_http_info).ordered
        expect(client).to have_received(:delete_rich_menu_with_http_info).with(rich_menu_id: "richmenu-old").ordered
        expect(client).not_to have_received(:delete_rich_menu_with_http_info).with(rich_menu_id: "richmenu-other")
      end

      it "既定に設定できなかったときは古いメニューを削除しない（表示中のメニューを失わない）" do
        allow(client).to receive(:set_default_rich_menu_with_http_info).and_return([ '{"message":"error"}', 500, {} ])

        expect { described_class.apply!(dashboard_url: dashboard_url) }.to raise_error(described_class::Error, /default.*500/)
        expect(client).not_to have_received(:delete_rich_menu_with_http_info)
      end
    end

    it "作成に失敗したら、ステータスと LINE の応答を含むエラーにして後続を呼ばない" do
      allow(client).to receive(:create_rich_menu_with_http_info).and_return([ '{"message":"The request body has 1 error(s)"}', 400, {} ])

      expect { described_class.apply!(dashboard_url: dashboard_url) }
        .to raise_error(described_class::Error, /create.*400.*The request body has 1 error/)
      expect(blob_client).not_to have_received(:set_rich_menu_image_with_http_info)
      expect(client).not_to have_received(:set_default_rich_menu_with_http_info)
    end

    it "画像のアップロードに失敗したら既定に設定しない" do
      allow(blob_client).to receive(:set_rich_menu_image_with_http_info).and_return([ '{"message":"invalid image"}', 400, {} ])

      expect { described_class.apply!(dashboard_url: dashboard_url) }.to raise_error(described_class::Error, /image.*400/)
      expect(client).not_to have_received(:set_default_rich_menu_with_http_info)
    end

    it "https でない URL・URL でない文字列・空は、LINE を呼ぶ前に拒否する" do
      [ "http://app.example.jp/", "app.example.jp", "javascript:alert(1)", "", nil ].each do |url|
        expect { described_class.apply!(dashboard_url: url) }.to raise_error(described_class::Error, /https/)
      end
      expect(client).not_to have_received(:get_rich_menu_list_with_http_info)
      expect(client).not_to have_received(:create_rich_menu_with_http_info)
    end
  end
end
