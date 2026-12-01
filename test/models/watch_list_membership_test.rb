# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class WatchListMembershipTest < DataCycleCore::TestCases::ActiveSupportTestCase
    before(:all) do
      @admin = DataCycleCore::User.find_by(email: 'admin@datacycle.at')
      tester = DataCycleCore::User.find_by(email: 'tester@datacycle.at')

      @in_foreign_list = create_article('Membership im fremden Merkzettel')
      @in_shared_list = create_article('Membership im geteilten Merkzettel')
      @in_own_list = create_article('Membership im eigenen Merkzettel')
      @in_my_selection = create_article('Membership in Meine Auswahl')
      @in_no_list = create_article('Membership ohne Merkzettel')
      @in_foreign_my_selection = create_article('Membership in fremder Meine Auswahl')

      DataCycleCore::WatchList.create!(full_path: 'Membership fremd', user: tester).things << @in_foreign_list
      DataCycleCore::WatchList.create!(full_path: 'Membership geteilt', user: tester, shared_users: [@admin]).things << @in_shared_list
      DataCycleCore::WatchList.create!(full_path: 'Membership eigen', user: @admin).things << [@in_own_list, @in_my_selection]
      @admin.my_selection.things << @in_my_selection
      DataCycleCore::WatchList.my_selection.find_or_create_by!(user_id: tester.id) { |w| w.full_path = 'Meine Auswahl' }.things << @in_foreign_my_selection
    end

    test 'memberships_for marks each content by the lists the viewer may access' do
      contents = [@in_foreign_list, @in_shared_list, @in_own_list, @in_my_selection, @in_no_list]

      memberships = DataCycleCore::WatchList.memberships_for(contents.map(&:id), DataCycleCore::Ability.new(@admin))

      assert_equal(
        {
          @in_foreign_list.id => nil,
          @in_shared_list.id => :listed,
          @in_own_list.id => :listed,
          @in_my_selection.id => :my_selection,
          @in_no_list.id => nil
        },
        memberships
      )
    end

    test "memberships_for stars only the viewer's own Meine Auswahl, also for a role that reads every list" do
      ability = DataCycleCore::Ability.new(@admin)
      ability.can :read, DataCycleCore::WatchList

      memberships = DataCycleCore::WatchList.memberships_for([@in_my_selection.id, @in_foreign_my_selection.id], ability)

      assert_equal({ @in_my_selection.id => :my_selection, @in_foreign_my_selection.id => :listed }, memberships)
    end

    test 'memberships_for asks nothing for no contents' do
      ability = DataCycleCore::Ability.new(@admin)

      assert_no_queries do
        assert_empty DataCycleCore::WatchList.memberships_for([], ability)
      end
    end

    private

    def create_article(name)
      DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: }, prevent_history: true)
    end
  end
end
