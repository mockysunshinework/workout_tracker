# Bot が返すテキスト（SPEC 4.2.1 / 4.2.3）。文言を一箇所に集め、挨拶とヘルプで入力案内を共有する
module LineMessages
  module_function

  # 記録フォーマット（短縮記法・SPEC 4.2.2 版 3.2）とコマンドの案内。
  # follow の挨拶・「ヘルプ」（11.1）・パース失敗の返信（9.5）・Web ダッシュボードで同じ例を使う。
  # 種目名の例はプリセットの正式名称にする（例をそのまま送れば 9.3 の完全一致で保存できる。
  # 略称の解決はエイリアス（SPEC 10 章 #17・未確定）の領分なので案内では約束しない）
  def input_guide
    <<~TEXT.chomp
      #{record_guide}

      「今日」で当日の記録、「履歴」で直近 7 日の記録、「ヘルプ」でこの案内を表示します。
    TEXT
  end

  # 「記録の書き方」コマンドの応答（SPEC 4.2.1・11.4。リッチメニューの「記録の書き方」ボタンが送る）。
  # 記録の書き方と例だけを返す。input_guide の前半と同じ文
  def record_guide
    <<~TEXT.chomp
      【記録の書き方】1 行 1 種目「種目名 重量/回数/セット数」
      ベンチプレス60/5/3 → 60kg × 5回 × 3セット
      ベンチプレス60/5 → セット数を省略すると 1セット
      ベンチプレス60/5 65/5 70/3 → 重量や回数が変わるときは並べて書く
      懸垂/10/3 → 自重は重量を空にする
    TEXT
  end

  # 「ヘルプ」コマンドの応答（SPEC 4.2.1・11.1）。記録フォーマットとコマンド一覧は input_guide がそのまま持つ
  def help
    input_guide
  end

  # 「今日」コマンドの応答（SPEC 4.2.1・11.2）。summaries は Workout#exercise_summaries。
  # 形はエコーバック（recorded）に揃え、保存できたかを入力と見比べて確かめられるようにする（SPEC 4.2.4）
  def today_summary(date, summaries)
    label = date.strftime("%-m/%-d")
    return "#{label} の記録はまだありません。\n「ヘルプ」で記録の書き方を表示します。" if summaries.empty?

    <<~TEXT.chomp
      #{label} の記録
      #{summary_lines(summaries).join("\n")}
      本日合計 #{summaries.sum(&:set_count)}セット
    TEXT
  end

  WEEKDAYS = %w[日 月 火 水 木 金 土].freeze

  # 「履歴」コマンドの応答（SPEC 4.2.1・11.3）。summaries_by_date は { 日付 => Workout#exercise_summaries } で、
  # 記録のある日だけを表示したい順に持つ。種目の行は today_summary と同じ形。
  # ダッシュボードの URL は記録が無くても付ける（過去の記録やグラフはそこで見られる）
  def history_summary(summaries_by_date, dashboard_url:)
    dashboard_link = "グラフと詳細はこちら\n#{dashboard_url}"
    if summaries_by_date.empty?
      return "直近 7 日の記録はありません。\n「ヘルプ」で記録の書き方を表示します。\n\n#{dashboard_link}"
    end

    days = summaries_by_date.map do |date, summaries|
      header = "#{date.strftime('%-m/%-d')}（#{WEEKDAYS[date.wday]}）合計 #{summaries.sum(&:set_count)}セット"
      [ header, *summary_lines(summaries) ].join("\n")
    end
    [ "直近 7 日の記録", days.join("\n\n") ].join("\n") + "\n\n#{dashboard_link}"
  end

  # 種目ごとの 1 行「ベンチプレス 60kg×5回×2セット / 65kg×3回×1セット（計3セット）」
  def summary_lines(summaries)
    summaries.map { |s| "#{s.exercise_name} #{format_groups(s.groups)}（計#{s.set_count}セット）" }
  end

  # 保存内容のエコーバック（SPEC 4.2.3）。グループごとに「重量×回数×セット数」を個別に列挙し、
  # 合算や省略で打ち間違い（例: `懸垂/10 /3` のスペース）が見えなくならないようにする（9.1・2026-09-16 決定）
  def recorded(saved)
    lines = saved.entries.map do |entry|
      "#{entry.exercise_name} #{format_groups(entry.groups)}（本日 計#{entry.daily_set_count}セット）"
    end
    <<~TEXT.chomp
      #{saved.performed_on.strftime('%-m/%-d')} の記録を保存しました
      #{lines.join("\n")}
      本日合計 #{saved.total_set_count}セット
    TEXT
  end

  # パース失敗の理由コード（RecordMessageParser::Error#reason）→ 利用者向けの説明
  PARSE_ERROR_REASONS = {
    empty_message: "内容が空です",
    too_many_lines: "1 回に送れるのは #{RecordMessageParser::MAX_LINES} 行までです",
    missing_exercise_name: "種目名がありません",
    missing_group: "重量/回数 の部分が見つかりません",
    invalid_group: "重量/回数/セット数 の形式が正しくありません",
    weight_out_of_range: "重量は 0〜999.9 の範囲で、小数は 1 桁までです",
    reps_out_of_range: "回数は 1〜#{RecordMessageParser::MAX_REPS} の範囲にしてください",
    sets_out_of_range: "セット数は 1〜#{RecordMessageParser::MAX_SETS} の範囲にしてください"
  }.freeze

  # パース失敗（SPEC 4.2.3）: 失敗した行と理由、全行未保存であること、正しい形式の例を返す。推測補正はしない
  def parse_failed(parse_result)
    details = parse_result.errors.map do |error|
      reason = PARSE_ERROR_REASONS.fetch(error.reason)
      error.line_number ? "#{error.line_number}行目「#{error.line}」: #{reason}" : reason
    end
    <<~TEXT.chomp
      記録の形式が読み取れなかった行があるため、保存していません（1 行でも失敗すると全行が未保存になります）。
      #{details.join("\n")}

      #{input_guide}
    TEXT
  end

  # 記録の形でないテキスト（SPEC 4.2.1「上記以外」）: 入力方法の案内
  def unrecognized
    "記録として読み取れませんでした。\n\n#{input_guide}"
  end

  # 保存時の検証エラー（例: 重量が必要な種目に自重で入力）: 理由と入力方法の案内
  def invalid(messages)
    <<~TEXT.chomp
      記録を保存できなかったため、保存していません。
      #{messages.join("\n")}

      #{input_guide}
    TEXT
  end

  # Quick Reply のボタン 1 つ分（label: 表示文字・display_text: 押したときの発言・data: postback）。
  # SDK の型への変換は LineBot.reply が行う
  Button = Data.define(:label, :display_text, :data)

  # LINE の上限（SPEC 4.3.1(2)「Quick Reply / postback の上限」・書記素クラスタ単位）
  BUTTON_LABEL_MAX = 20
  DISPLAY_TEXT_MAX = 300

  # 未知の種目に対する候補提示の案内文（SPEC 4.3.1(2) 手順 3・4）。入力名はここに出し、ボタンには入れない
  def candidate_prompt(pending:, candidates:)
    name = pending.current_unknown["exercise_name"]
    question = candidates.any? ? "どれを記録しますか？" : "新規種目として登録しますか？"
    "「#{name}」に一致する種目がありません。#{question}"
  end

  # 候補（最大 4）→ 新規種目として登録（固定文言）→ キャンセル。data は識別子のみ（LinePostback）
  def candidate_buttons(pending:, candidates:)
    name = pending.current_unknown["exercise_name"]
    exercise_buttons = candidates.map do |exercise|
      Button.new(label: truncate_label(exercise.name), display_text: truncate_display_text(exercise.name),
                 data: LinePostback.encode(action: :choose, pending_id: pending.id, exercise_id: exercise.id))
    end
    exercise_buttons + [
      Button.new(label: "新規種目として登録", display_text: truncate_display_text("#{name}を新規種目として登録"),
                 data: LinePostback.encode(action: :create, pending_id: pending.id)),
      Button.new(label: "キャンセル", display_text: "キャンセル",
                 data: LinePostback.encode(action: :cancel, pending_id: pending.id))
    ]
  end

  # 候補選択で保存した直後の別名確認（SPEC 4.3.1(4)）。エコーバックの末尾に 1 行で添える。
  # 略称と種目名は別名行から取る（保留は保存時に消えている）
  def alias_question(exercise_alias)
    "今後「#{exercise_alias.alias}」は#{exercise_alias.exercise.name}として記録しますか？"
  end

  def alias_buttons(exercise_alias)
    [
      Button.new(label: "はい", display_text: "はい",
                 data: LinePostback.encode(action: :alias_confirm, alias_id: exercise_alias.id)),
      Button.new(label: "いいえ", display_text: "いいえ",
                 data: LinePostback.encode(action: :alias_decline, alias_id: exercise_alias.id))
    ]
  end

  def alias_confirmed(exercise_alias)
    "今後「#{exercise_alias.alias}」は#{exercise_alias.exercise.name}として記録します。"
  end

  # いいえ は記憶しない（次に同じ略称で候補を選べばまた確認が出る）
  def alias_declined(exercise_alias)
    "「#{exercise_alias.alias}」は別名として登録しませんでした。次回も候補から選べます。"
  end

  # 該当する確認待ちの別名行が無い（作り直された・確認済み・削除済み）
  def stale_alias
    "この確認は無効になりました。"
  end

  # 保留が見つからない・期限切れ（SPEC 4.3.1(3)）: 再入力を案内する
  def stale_pending
    "この選択は無効になりました（時間切れ、または新しい入力に置き換わっています）。お手数ですが、もう一度記録を送ってください。"
  end

  def cancelled
    "キャンセルしました。記録は保存していません。"
  end

  # 20 文字を超える label は 19 文字＋「…」（書記素クラスタ単位。String#length ではない）
  def truncate_label(text)
    truncate_graphemes(text, BUTTON_LABEL_MAX)
  end

  def truncate_display_text(text)
    truncate_graphemes(text, DISPLAY_TEXT_MAX)
  end

  def truncate_graphemes(text, max)
    clusters = text.grapheme_clusters
    return text if clusters.size <= max

    clusters.first(max - 1).join + "…"
  end

  # グループ（weight_kg / reps / sets を持つもの）の列 →「60kg×5回×2セット / 65kg×3回×1セット」
  def format_groups(groups)
    groups.map { |g| "#{format_weight(g.weight_kg)}×#{g.reps}回×#{g.sets}セット" }.join(" / ")
  end

  # 自重（nil）は「自重」、それ以外は末尾の .0 を落として kg を付ける（60 → 60kg、62.5 → 62.5kg）
  def format_weight(weight_kg)
    return "自重" if weight_kg.nil?

    "#{weight_kg.to_s('F').delete_suffix('.0')}kg"
  end

  # 新規の友だち追加（SPEC 4.2.1 follow・新規）
  def welcome
    "友だち追加ありがとうございます！\nトレーニングの記録をこのトークに送るだけで保存できます。\n\n#{input_guide}"
  end

  # ブロック解除後の再追加（SPEC 4.2.1 follow・既存）。記録は残っていることを伝える
  def welcome_back
    "おかえりなさい！これまでの記録はそのまま残っています。\n\n#{input_guide}"
  end
end
