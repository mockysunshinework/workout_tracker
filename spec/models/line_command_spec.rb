require "rails_helper"

# 11 章 コマンドの一致規則（SPEC 4.2.1）: 本文全体がコマンド名と一致した場合だけを対象にする
RSpec.describe LineCommand do
  describe ".match" do
    it "コマンド名と一致すれば対応するシンボルを返す" do
      expect(described_class.match("ヘルプ")).to eq :help
      expect(described_class.match("今日")).to eq :today
      expect(described_class.match("履歴")).to eq :history
      expect(described_class.match("記録の書き方")).to eq :record_guide
    end

    it "前後の空白（全角を含む）と改行は無視する" do
      expect(described_class.match(" ヘルプ　\n")).to eq :help
      expect(described_class.match("　今日 ")).to eq :today
    end

    it "半角カナは全角と同じに扱う（NFKC）" do
      expect(described_class.match("ﾍﾙﾌﾟ")).to eq :help
    end

    it "コマンド名を含むだけの文・記録・空文字は nil" do
      expect(described_class.match("ヘルプお願いします")).to be_nil
      expect(described_class.match("今日の記録")).to be_nil
      expect(described_class.match("履歴を見せて")).to be_nil
      expect(described_class.match("記録")).to be_nil
      expect(described_class.match("記録する")).to be_nil
      expect(described_class.match("ベンチプレス60/5/3")).to be_nil
      expect(described_class.match("")).to be_nil
    end
  end
end
