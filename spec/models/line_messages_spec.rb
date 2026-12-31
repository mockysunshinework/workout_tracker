require "rails_helper"

# 9.2 入力案内を短縮記法（SPEC 4.2.2・版 3.2）に差し替える。挨拶・ヘルプ・失敗返信で共用される文言
RSpec.describe LineMessages do
  describe ".input_guide" do
    it "短縮記法の例（種目名 重量/回数/セット数・自重・複数グループ）を含み、旧記法の例を含まない" do
      guide = described_class.input_guide

      expect(guide).to include("ベンチプレス60/5/3")
      expect(guide).to include("懸垂/10/3")
      expect(guide).to include("ベンチプレス60/5 65/5")
      expect(guide).not_to include("60kg 10回")
    end

    # 例はプリセットの正式名称で書く。9.3 の完全一致照合で例をそのまま送っても保存され、
    # 略称（エイリアス・SPEC 10 章 #17 で未確定）が使えると約束しない
    it "種目名の例は略称ではなく正式名称を使う" do
      expect(described_class.input_guide).not_to match(/ベンチ\d/)
    end
  end

  # 9.4 保存内容のエコーバック（SPEC 4.2.3）。グループごとに重量×回数×セット数を個別に列挙し、
  # 合算や省略で打ち間違いが見えなくならないようにする（plan 9.1・2026-09-16 決定）
  describe ".recorded" do
    def group(weight_kg, reps, sets)
      RecordMessageParser::Group.new(weight_kg: weight_kg && BigDecimal(weight_kg.to_s), reps: reps, sets: sets)
    end

    let(:saved) do
      RecordMessageHandler::Saved.new(
        performed_on: Date.new(2026, 9, 18),
        entries: [
          RecordMessageHandler::SavedEntry.new(exercise_name: "ベンチプレス", groups: [ group(60, 5, 2), group(62.5, 5, 1) ], daily_set_count: 4),
          RecordMessageHandler::SavedEntry.new(exercise_name: "懸垂", groups: [ group(nil, 10, 3) ], daily_set_count: 3)
        ],
        total_set_count: 7
      )
    end

    it "日付・種目ごとのグループ列挙・種目の当日セット数・当日合計を含む" do
      text = described_class.recorded(saved)

      expect(text).to include("9/18")
      expect(text).to include("ベンチプレス 60kg×5回×2セット / 62.5kg×5回×1セット（本日 計4セット）")
      expect(text).to include("懸垂 自重×10回×3セット（本日 計3セット）")
      expect(text).to include("本日合計 7セット")
    end

    it "重量は末尾の .0 を付けずに表示する" do
      expect(described_class.recorded(saved)).not_to include("60.0")
    end
  end

  # 9.5 エラー応答（SPEC 4.2.3 / 4.2.1）
  describe ".parse_failed" do
    it "失敗した行と理由、全行未保存であること、入力例（input_guide）を含む" do
      result = RecordMessageParser.call("ベンチプレス60/5\nベンチプレス60/\nベンチプレス1000/5")
      text = described_class.parse_failed(result)

      expect(text).to include("保存していません")
      expect(text).to include("2行目「ベンチプレス60/」")
      expect(text).to include("3行目「ベンチプレス1000/5」")
      expect(text).to match(/3行目.*重量/)
      expect(text).not_to include("1行目")
      expect(text).to include(described_class.input_guide)
    end

    it "メッセージ全体の失敗（行数超過）は行番号なしで理由を示す" do
      result = RecordMessageParser.call(Array.new(21) { |i| "種目#{i} 60/5" }.join("\n"))
      text = described_class.parse_failed(result)

      expect(text).to include("20 行")
      expect(text).not_to include("行目")
    end
  end

  describe ".unrecognized" do
    it "記録として読み取れなかったことと入力案内を返す" do
      text = described_class.unrecognized

      expect(text).to include("読み取れませんでした")
      expect(text).to include(described_class.input_guide)
    end
  end

  describe ".invalid" do
    it "保存できなかった理由と入力案内を返す" do
      text = described_class.invalid([ "ベンチプレス: 重量を入力してください" ])

      expect(text).to include("保存していません")
      expect(text).to include("ベンチプレス: 重量を入力してください")
      expect(text).to include(described_class.input_guide)
    end
  end

  # 10.5 候補提示（SPEC 4.3.1(2) 手順 3・4、ボタン構成は 10.2 の決定）
  describe ".candidate_prompt / .candidate_buttons" do
    let(:user) { create(:user) }
    let(:pending) { create(:pending_workout_entry, user: user) } # 1 行目の未知種目は「ベンチ」
    let(:candidates) { [ create(:exercise, :preset, name: "ベンチプレス"), create(:exercise, :preset, name: "インクラインベンチプレス") ] }

    it "候補があるときの案内文は入力名と選択を促す文" do
      expect(described_class.candidate_prompt(pending: pending, candidates: candidates))
        .to eq "「ベンチ」に一致する種目がありません。どれを記録しますか？"
    end

    it "候補がないときの案内文は新規登録かキャンセルを促す文" do
      expect(described_class.candidate_prompt(pending: pending, candidates: []))
        .to eq "「ベンチ」に一致する種目がありません。新規種目として登録しますか？"
    end

    it "ボタンは候補 → 新規種目として登録（固定文言） → キャンセル の順で、data には id だけを入れる" do
      buttons = described_class.candidate_buttons(pending: pending, candidates: candidates)

      expect(buttons.map(&:label)).to eq [ "ベンチプレス", "インクラインベンチプレス", "新規種目として登録", "キャンセル" ]
      expect(buttons.map(&:display_text)).to eq [ "ベンチプレス", "インクラインベンチプレス", "ベンチを新規種目として登録", "キャンセル" ]
      expect(buttons.map(&:data)).to eq [
        "action=choose&pending_id=#{pending.id}&exercise_id=#{candidates[0].id}",
        "action=choose&pending_id=#{pending.id}&exercise_id=#{candidates[1].id}",
        "action=create&pending_id=#{pending.id}",
        "action=cancel&pending_id=#{pending.id}"
      ]
    end

    it "候補がなければ新規登録とキャンセルの 2 つだけ" do
      expect(described_class.candidate_buttons(pending: pending, candidates: []).map(&:label)).to eq [ "新規種目として登録", "キャンセル" ]
    end

    it "label が 20 文字を超える種目名は 19 文字＋「…」に書記素単位で切り詰め、displayText は切り詰めない" do
      long = create(:exercise, user: user, name: "ア" * 21)
      exact = create(:exercise, user: user, name: "イ" * 20)

      buttons = described_class.candidate_buttons(pending: pending, candidates: [ long, exact ])

      expect(buttons[0].label).to eq "#{"ア" * 19}…"
      expect(buttons[0].label.grapheme_clusters.size).to eq 20
      expect(buttons[0].display_text).to eq "ア" * 21
      expect(buttons[1].label).to eq "イ" * 20
    end
  end

  # 10.6 postback への返信（SPEC 4.3.1(3)(4)）
  describe "postback への返信文" do
    let(:user) { create(:user) }
    let(:bench) { create(:exercise, :preset, name: "ベンチプレス") }
    let(:exercise_alias) { create(:exercise_alias, user: user, exercise: bench, alias: "ベンチ") }

    it "別名確認の文は略称と種目名を別名行から取る" do
      expect(described_class.alias_question(exercise_alias)).to eq "今後「ベンチ」はベンチプレスとして記録しますか？"
    end

    it "別名確認のボタンは はい / いいえ で、data には別名 id だけを入れる" do
      buttons = described_class.alias_buttons(exercise_alias)

      expect(buttons.map(&:label)).to eq %w[はい いいえ]
      expect(buttons.map(&:display_text)).to eq %w[はい いいえ]
      expect(buttons.map(&:data)).to eq [
        "action=alias_confirm&alias_id=#{exercise_alias.id}", "action=alias_decline&alias_id=#{exercise_alias.id}"
      ]
    end

    it "はい / いいえ の返信は略称と種目名を含む" do
      expect(described_class.alias_confirmed(exercise_alias)).to eq "今後「ベンチ」はベンチプレスとして記録します。"
      expect(described_class.alias_declined(exercise_alias)).to include("「ベンチ」").and include("登録しませんでした")
    end

    it "無効になった別名確認には「この確認は無効になりました」と返す" do
      expect(described_class.stale_alias).to include("この確認は無効になりました")
    end

    it "無効になった保留（置き換え・期限切れ）には再入力を案内する" do
      expect(described_class.stale_pending).to include("もう一度").and include("送ってください")
    end

    it "キャンセルは何も保存していないことを伝える" do
      expect(described_class.cancelled).to include("キャンセル").and include("保存していません")
    end
  end

  # 11.2 「今日」コマンドの応答（SPEC 4.2.1）。形はエコーバック（.recorded）に揃える
  describe ".today_summary" do
    def summary(name, *groups)
      groups = groups.map { |weight_kg, reps, sets| Workout::SetGroup.new(weight_kg: weight_kg && BigDecimal(weight_kg.to_s), reps: reps, sets: sets) }
      Workout::ExerciseSummary.new(exercise_name: name, groups: groups)
    end

    it "日付・種目ごとのグループ列挙と種目のセット数・当日合計を含む" do
      text = described_class.today_summary(Date.new(2026, 11, 5), [ summary("ベンチプレス", [ 60, 5, 2 ], [ 62.5, 5, 1 ]), summary("懸垂", [ nil, 10, 3 ]) ])

      expect(text).to eq <<~TEXT.chomp
        11/5 の記録
        ベンチプレス 60kg×5回×2セット / 62.5kg×5回×1セット（計3セット）
        懸垂 自重×10回×3セット（計3セット）
        本日合計 6セット
      TEXT
    end

    it "記録が無ければ、まだ記録がないことと記録の書き方の案内先を返す" do
      text = described_class.today_summary(Date.new(2026, 11, 5), [])

      expect(text).to include("11/5 の記録はまだありません").and include("ヘルプ")
    end
  end

  # 11.3 「履歴」コマンドの応答（SPEC 4.2.1）。種目の行は .today_summary と同じ形
  describe ".history_summary" do
    def summary(name, *groups)
      groups = groups.map { |weight_kg, reps, sets| Workout::SetGroup.new(weight_kg: weight_kg && BigDecimal(weight_kg.to_s), reps: reps, sets: sets) }
      Workout::ExerciseSummary.new(exercise_name: name, groups: groups)
    end

    let(:url) { "https://app.example.jp/" }

    it "渡された順に、日付（曜日）と日ごとの合計・種目の行を並べ、末尾に URL を付ける" do
      text = described_class.history_summary(
        { Date.new(2026, 12, 5) => [ summary("ベンチプレス", [ 60, 5, 2 ]), summary("懸垂", [ nil, 10, 3 ]) ],
          Date.new(2026, 11, 30) => [ summary("スクワット", [ 80, 5, 1 ]) ] },
        dashboard_url: url
      )

      expect(text).to eq <<~TEXT.chomp
        直近 7 日の記録
        12/5（土）合計 5セット
        ベンチプレス 60kg×5回×2セット（計2セット）
        懸垂 自重×10回×3セット（計3セット）

        11/30（月）合計 1セット
        スクワット 80kg×5回×1セット（計1セット）

        グラフと詳細はこちら
        https://app.example.jp/
      TEXT
    end

    it "記録が無ければ、記録がないことと記録の書き方の案内先を返し、URL は付ける" do
      text = described_class.history_summary({}, dashboard_url: url)

      expect(text).to include("直近 7 日の記録はありません").and include("ヘルプ").and end_with("グラフと詳細はこちら\n#{url}")
    end
  end

  # 11.4 「記録の書き方」コマンドの応答（SPEC 4.2.1）。input_guide のうち記録の書き方の部分
  describe ".record_guide" do
    it "記録の書き方と 4 つの例を含み、コマンドの案内は含まない" do
      text = described_class.record_guide

      expect(text).to include("【記録の書き方】").and include("ベンチプレス60/5/3").and include("ベンチプレス60/5 →")
        .and include("ベンチプレス60/5 65/5 70/3").and include("懸垂/10/3")
      expect(text).not_to include("「ヘルプ」")
    end

    it "input_guide は同じ書き方の説明で始まる（例を二重に持たない）" do
      expect(described_class.input_guide).to start_with(described_class.record_guide)
    end
  end

  it "welcome / welcome_back は input_guide を含む" do
    expect(described_class.welcome).to include(described_class.input_guide)
    expect(described_class.welcome_back).to include(described_class.input_guide)
  end
end
