require 'fastlane/action'
require_relative '../helper/sq_ci_tools_merged_branches_helper'
require_relative '../options/gitlab'

module Fastlane
  module Actions
    class SqCiToolsCollectMergedBranchesAction < Action
      def self.run(params)
        Helper::SqCiToolsMergedBranchesHelper.collect(
          repo_path: params[:repo_path],
          base: params[:base],
          head: params[:head],
          submodule_paths: params[:submodule_paths],
          ignore_branches: params[:ignore_branches],
          submodule_gitlab_projects: params[:submodule_gitlab_projects],
          gitlab_api_url: params[:gitlab_api_url],
          gitlab_token: params[:gitlab_token],
          gitlab_project_id: params[:gitlab_project_id]
        )
      end

      def self.description
        'Collect merged branch names from git history'
      end

      def self.details
        ''
      end

      def self.available_options
        [
          FastlaneCore::ConfigItem.new(
            key: :base,
            description: 'Нижняя граница диапазона. Коммиты, достижимые из этого рефа или SHA, в выборку не входят, в том числе внутри вложенных веток. Для сборки version/* это то, что уже есть в мастере. Для сборки самого master сюда передают тег или SHA прошлого релиза: tip master совпадает с head, и диапазон иначе пуст',
            optional: true,
            default_value: 'origin/master',
            type: String
          ),
          FastlaneCore::ConfigItem.new(
            key: :head,
            description: 'Верхняя граница диапазона, обычно текущий коммит сборки. В выборку входят merge-коммиты, которые есть в head и которых нет в base',
            optional: true,
            default_value: 'HEAD',
            type: String
          ),
          FastlaneCore::ConfigItem.new(
            key: :repo_path,
            description: 'Каталог git-репозитория, в котором ищется история. Нужен, когда fastlane запущен не из корня. По умолчанию берётся корень текущего репозитория',
            optional: true,
            type: String
          ),
          FastlaneCore::ConfigItem.new(
            key: :submodule_paths,
            description: 'Пути подмодулей относительно корня. По каждому пути сравниваются указатели на base и на head. Если SHA различаются, тот же сбор запускается внутри подмодуля. Если пути нет на base, нижней границей становится указатель из первого коммита диапазона, добавившего подмодуль',
            optional: true,
            default_value: [],
            type: Array
          ),
          FastlaneCore::ConfigItem.new(
            key: :ignore_branches,
            description: 'Имена веток, которые означают синхронизацию целевой ветки, а не новую работу. Такая ветка не попадает в результат и не разворачивается, чтобы не подтянуть всю историю мастера',
            optional: true,
            default_value: ['master', 'main'],
            type: Array
          ),
          FastlaneCore::ConfigItem.new(
            key: :submodule_gitlab_projects,
            description: 'Хеш пути подмодуля к id или пути его проекта в GitLab. По нему запрос merge request идёт в проект подмодуля. Без записи для пути этот шаг в подмодуле пропускается',
            optional: true,
            default_value: {},
            type: Hash
          )
        ] + Options::Gitlab.options
      end

      def self.return_type
        :array
      end

      def self.return_value
        'Array of merged branches with repo and branch name'
      end

      def self.authors
        ['Semen Kologrivov']
      end

      def self.is_supported?(_)
        true
      end
    end
  end
end
