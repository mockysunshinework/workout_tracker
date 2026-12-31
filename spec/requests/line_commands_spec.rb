require "rails_helper"

# 11 章 コマンド（SPEC 4.2.1）: テキストがコマンドに一致したら、記録としては扱わずコマンドの応答を返信する。
# LINE API（Reply）は LineBot のクライアントを差し替えてモックする（8.9 / 9.4 と同じ方式）
RSpec.describe "LINE Webhook: コマンド", type: :request do
  let(:channel_secret) { "test-channel-secret" }
  let(:line_user_id) { "U1234567890abcdef1234567890abcdef" }
  let(:client) { instance_double(Line::Bot::V2::MessagingApi::ApiClient) }
  let!(:user) { create(:user, line_user_id: line_user_id) }

  before do
    allow(LineBot).to receive(:channel_secret).and_return(channel_secret)
    allow(LineBot).to receive(:client).and_return(client)
    allow(client).to receive(:reply_message_with_http_info).and_return([ nil, 200, {} ])
  end

  def post_event(event)
    content = { destination: "U0000", events: [ event ] }.to_json
    signature = Base64.strict_encode64(OpenSSL::HMAC.digest("SHA256", channel_secret, content))
    post webhooks_line_path, params: content,
         headers: { "CONTENT_TYPE" => "application/json", "X-Line-Signature" => signature }
  end

  def text_event(text, webhook_event_id: "01MESSAGE00000000000000003")
    {
      type: "message", message: { type: "text", id: "468789577898262530", text: text, quoteToken: "q-token" },
      webhookEventId: webhook_event_id, deliveryContext: { isRedelivery: false },
      timestamp: 1_789_000_000_000, source: { type: "user", userId: line_user_id },
      replyToken: "reply-token-1", mode: "active"
    }
  end

  def replied_text
    texts = []
    expect(client).to have_received(:reply_message_with_http_info).once do |reply_message_request:|
      expect(reply_message_request.reply_token).to eq "reply-token-1"
      texts.concat(reply_message_request.messages.map(&:text))
    end
    texts.join
  end

  # 11.1
  describe "ヘルプ" do
    it "記録フォーマットとコマンド一覧だけを返信する（読み取り失敗の前置きを付けない）" do
      post_event(text_event("ヘルプ"))

      expect(response).to have_http_status(:ok)
      expect(replied_text).to eq LineMessages.help
      expect(LineMessages.help).to include("ベンチプレス60/5/3").and include("「今日」").and include("「履歴」").and include("「ヘルプ」")
    end

    it "前後の空白（全角を含む）・改行と半角カナは無視して一致させる" do
      post_event(text_event(" ﾍﾙﾌﾟ　\n"))

      expect(replied_text).to eq LineMessages.help
    end

    it "コマンドを含むだけの文は一致させず、その他テキストとして扱う" do
      post_event(text_event("ヘルプお願いします"))

      expect(replied_text).to include("記録として読み取れませんでした。")
    end

    it "何も保存せず、保留中の入力も消さない" do
      pending_entry = create(:pending_workout_entry, user: user)

      post_event(text_event("ヘルプ"))

      expect(Workout.count).to eq 0
      expect(PendingWorkoutEntry.exists?(pending_entry.id)).to be true
    end

    it "同じイベントの再送には返信しない（冪等性・SPEC 4.2.4）" do
      2.times { post_event(text_event("ヘルプ")) }

      expect(client).to have_received(:reply_message_with_http_info).once
    end
  end

  # 11.2
  describe "今日" do
    let(:bench) { create(:exercise, :preset, name: "ベンチプレス") }
    let(:pull_up) { create(:exercise, :preset, name: "懸垂", bodyweight: true) }
    let(:date_label) { Date.current.strftime("%-m/%-d") }

    def add_sets(workout, exercise, *sets)
      workout.append_sets!(exercise: exercise, sets: sets.map { |weight_kg, reps| { weight_kg: weight_kg, reps: reps } })
    end

    it "記録あり: 当日の記録を種目ごとに「重量×回数×セット数」で返信する" do
      workout = create(:workout, user: user, performed_on: Date.current)
      add_sets(workout, bench, [ 60, 5 ], [ 60, 5 ], [ 65, 3 ])
      add_sets(workout, pull_up, [ nil, 10 ])

      post_event(text_event("今日"))

      expect(response).to have_http_status(:ok)
      expect(replied_text).to eq <<~TEXT.chomp
        #{date_label} の記録
        ベンチプレス 60kg×5回×2セット / 65kg×3回×1セット（計3セット）
        懸垂 自重×10回×1セット（計1セット）
        本日合計 4セット
      TEXT
    end

    it "記録なし: まだ記録がないことを返信し、当日の workout を作らない" do
      post_event(text_event("今日"))

      expect(response).to have_http_status(:ok)
      expect(replied_text).to include("#{date_label} の記録はまだありません")
      expect(Workout.count).to eq 0
    end

    it "セットが 1 つも無い workout（Web で全セットを削除した日）は記録なしとして扱う" do
      create(:workout, user: user, performed_on: Date.current)

      post_event(text_event("今日"))

      expect(replied_text).to include("#{date_label} の記録はまだありません")
    end

    it "他のユーザーの記録と、前日の記録は含めない" do
      add_sets(create(:workout, user: create(:user), performed_on: Date.current), bench, [ 100, 1 ])
      add_sets(create(:workout, user: user, performed_on: Date.yesterday), bench, [ 90, 2 ])
      add_sets(create(:workout, user: user, performed_on: Date.current), bench, [ 60, 5 ])

      post_event(text_event("今日"))

      expect(replied_text).to include("60kg×5回×1セット").and include("本日合計 1セット")
      expect(replied_text).not_to include("100kg")
      expect(replied_text).not_to include("90kg")
    end

    # 「当日」は JST の日付（SPEC 4.2.2 の記録日と同じ基準）。UTC ではまだ前日の時刻で確かめる
    it "日付の境界: JST 0 時過ぎは新しい日として扱う" do
      add_sets(create(:workout, user: user, performed_on: Date.new(2026, 11, 24)), bench, [ 90, 2 ])
      add_sets(create(:workout, user: user, performed_on: Date.new(2026, 11, 25)), bench, [ 60, 5 ])

      travel_to(Time.zone.local(2026, 11, 25, 0, 5)) { post_event(text_event("今日")) }

      expect(replied_text).to include("11/25 の記録").and include("60kg×5回×1セット")
      expect(replied_text).not_to include("90kg")
    end

    it "前後の空白は無視して一致させる" do
      post_event(text_event("　今日 "))

      expect(replied_text).to include("の記録はまだありません")
    end
  end

  # 11.3
  describe "履歴" do
    let(:bench) { create(:exercise, :preset, name: "ベンチプレス") }
    let(:pull_up) { create(:exercise, :preset, name: "懸垂", bodyweight: true) }
    let(:today) { Date.new(2026, 12, 5) }

    def add_sets(workout, exercise, *sets)
      workout.append_sets!(exercise: exercise, sets: sets.map { |weight_kg, reps| { weight_kg: weight_kg, reps: reps } })
    end

    def workout_on(date, owner: user)
      create(:workout, user: owner, performed_on: date)
    end

    def post_history
      travel_to(today.in_time_zone.change(hour: 12)) { post_event(text_event("履歴")) }
    end

    it "記録あり: 記録のある日を新しい順に並べ、末尾にダッシュボードの URL を付けて返信する" do
      add_sets(workout_on(Date.new(2026, 12, 3)), bench, [ 62.5, 5 ])
      todays_workout = workout_on(today)
      add_sets(todays_workout, bench, [ 60, 5 ], [ 60, 5 ], [ 65, 3 ])
      add_sets(todays_workout, pull_up, [ nil, 10 ])

      post_history

      expect(response).to have_http_status(:ok)
      expect(replied_text).to eq <<~TEXT.chomp
        直近 7 日の記録
        12/5（土）合計 4セット
        ベンチプレス 60kg×5回×2セット / 65kg×3回×1セット（計3セット）
        懸垂 自重×10回×1セット（計1セット）

        12/3（木）合計 1セット
        ベンチプレス 62.5kg×5回×1セット（計1セット）

        グラフと詳細はこちら
        #{root_url}
      TEXT
    end

    it "記録なし: 記録がないこととダッシュボードの URL を返信し、workout を作らない" do
      post_history

      expect(response).to have_http_status(:ok)
      expect(replied_text).to include("直近 7 日の記録はありません").and end_with("グラフと詳細はこちら\n#{root_url}")
      expect(Workout.count).to eq 0
    end

    it "範囲は当日を含む 7 日間: 6 日前は含め、7 日前は含めない" do
      add_sets(workout_on(today - 6), bench, [ 70, 1 ])
      add_sets(workout_on(today - 7), bench, [ 80, 1 ])

      post_history

      expect(replied_text).to include("11/29（日）").and include("70kg")
      expect(replied_text).not_to include("11/28")
      expect(replied_text).not_to include("80kg")
    end

    it "他のユーザーの記録は含めず、セットが 1 つも無い日は載せない" do
      add_sets(workout_on(today, owner: create(:user)), bench, [ 100, 1 ])
      workout_on(today - 1)
      add_sets(workout_on(today - 2), bench, [ 60, 5 ])

      post_history

      expect(replied_text).to include("12/3（木）").and include("60kg×5回×1セット")
      expect(replied_text).not_to include("100kg")
      expect(replied_text).not_to include("12/4")
      expect(replied_text).not_to include("12/5")
    end

    # 「直近 7 日」は JST の日付で数える（SPEC 4.2.2 の記録日と同じ基準）。UTC ではまだ前日の時刻で確かめる
    it "日付の境界: JST 0 時過ぎは新しい日を起点にする" do
      add_sets(workout_on(today - 7), bench, [ 80, 1 ])
      add_sets(workout_on(today - 6), bench, [ 70, 1 ])

      travel_to(Time.zone.local(2026, 12, 6, 0, 5)) { post_event(text_event("履歴")) }

      expect(replied_text).to include("直近 7 日の記録はありません")
    end

    it "前後の空白は無視して一致させ、何も保存しない" do
      post_event(text_event("　履歴 "))

      expect(replied_text).to include("直近 7 日の記録はありません")
      expect(Workout.count).to eq 0
    end
  end

  # 11.4 リッチメニューの「記録の書き方」ボタンが送るテキスト（SPEC 4.2.1 / 4.2.5）
  describe "記録の書き方" do
    it "記録の書き方だけを返信する（読み取り失敗の前置きもコマンドの案内も付けない）" do
      post_event(text_event("記録の書き方"))

      expect(response).to have_http_status(:ok)
      expect(replied_text).to eq LineMessages.record_guide
      expect(replied_text).to include("ベンチプレス60/5/3").and include("懸垂/10/3")
      expect(replied_text).not_to include("記録として読み取れませんでした。")
      expect(replied_text).not_to include("「ヘルプ」")
    end

    it "何も保存せず、保留中の入力も消さない" do
      pending_entry = create(:pending_workout_entry, user: user)

      post_event(text_event("記録の書き方"))

      expect(Workout.count).to eq 0
      expect(PendingWorkoutEntry.exists?(pending_entry.id)).to be true
    end
  end
end
