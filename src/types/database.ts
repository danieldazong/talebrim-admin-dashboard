export type Json =
  | string
  | number
  | boolean
  | null
  | { [key: string]: Json | undefined }
  | Json[]

export type Database = {
  // Allows to automatically instantiate createClient with right options
  // instead of createClient<Database, { PostgrestVersion: 'XX' }>(URL, KEY)
  __InternalSupabase: {
    PostgrestVersion: "14.17"
  }
  graphql_public: {
    Tables: {
      [_ in never]: never
    }
    Views: {
      [_ in never]: never
    }
    Functions: {
      graphql: {
        Args: {
          extensions?: Json
          operationName?: string
          query?: string
          variables?: Json
        }
        Returns: Json
      }
    }
    Enums: {
      [_ in never]: never
    }
    CompositeTypes: {
      [_ in never]: never
    }
  }
  public: {
    Tables: {
      activity_log: {
        Row: {
          actor_id: string
          book_id: string | null
          chapter_id: string | null
          created_at: string
          episode_id: string | null
          id: string
          message: string
          series_id: string | null
        }
        ComputedFields: never
        Insert: {
          actor_id: string
          book_id?: string | null
          chapter_id?: string | null
          created_at?: string
          episode_id?: string | null
          id?: string
          message: string
          series_id?: string | null
        }
        Update: {
          actor_id?: string
          book_id?: string | null
          chapter_id?: string | null
          created_at?: string
          episode_id?: string | null
          id?: string
          message?: string
          series_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "activity_log_book_id_fkey"
            columns: ["book_id"]
            isOneToOne: false
            referencedRelation: "books"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "activity_log_book_id_fkey"
            columns: ["book_id"]
            isOneToOne: false
            referencedRelation: "books_catalog"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "activity_log_book_id_fkey"
            columns: ["book_id"]
            isOneToOne: false
            referencedRelation: "chapters_needing_attention"
            referencedColumns: ["book_id"]
          },
          {
            foreignKeyName: "activity_log_chapter_id_fkey"
            columns: ["chapter_id"]
            isOneToOne: false
            referencedRelation: "chapters"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "activity_log_chapter_id_fkey"
            columns: ["chapter_id"]
            isOneToOne: false
            referencedRelation: "chapters_catalog"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "activity_log_chapter_id_fkey"
            columns: ["chapter_id"]
            isOneToOne: false
            referencedRelation: "chapters_list"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "activity_log_chapter_id_fkey"
            columns: ["chapter_id"]
            isOneToOne: false
            referencedRelation: "chapters_needing_attention"
            referencedColumns: ["chapter_id"]
          },
          {
            foreignKeyName: "activity_log_episode_id_fkey"
            columns: ["episode_id"]
            isOneToOne: false
            referencedRelation: "episodes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "activity_log_episode_id_fkey"
            columns: ["episode_id"]
            isOneToOne: false
            referencedRelation: "episodes_catalog"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "activity_log_series_id_fkey"
            columns: ["series_id"]
            isOneToOne: false
            referencedRelation: "series"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "activity_log_series_id_fkey"
            columns: ["series_id"]
            isOneToOne: false
            referencedRelation: "series_catalog"
            referencedColumns: ["id"]
          },
        ]
      }
      app_config: {
        Row: {
          comment_auto_hide_reports: number
          comment_blocked_words: string[]
          comment_limit_per_day: number
          comment_limit_per_minute: number
          comments_enabled: boolean
          daily_reward_ladder: number[]
          default_coins_per_episode: number
          default_free_episodes: number
          earned_coin_expiry_days: number
          id: number
          min_supported_app_version: string | null
          poster_cdn_domain: string
          rest_of_series_discount_pct: number
          social_proof: NonNullable<Json>
          streak_saver_per_week: number
          updated_at: string
          wait_unlock_enabled: boolean
          wait_unlock_hours: number
        }
        ComputedFields: never
        Insert: {
          comment_auto_hide_reports?: number
          comment_blocked_words?: string[]
          comment_limit_per_day?: number
          comment_limit_per_minute?: number
          comments_enabled?: boolean
          daily_reward_ladder?: number[]
          default_coins_per_episode: number
          default_free_episodes: number
          earned_coin_expiry_days?: number
          id?: number
          min_supported_app_version?: string | null
          poster_cdn_domain: string
          rest_of_series_discount_pct?: number
          social_proof: NonNullable<Json>
          streak_saver_per_week?: number
          updated_at?: string
          wait_unlock_enabled?: boolean
          wait_unlock_hours?: number
        }
        Update: {
          comment_auto_hide_reports?: number
          comment_blocked_words?: string[]
          comment_limit_per_day?: number
          comment_limit_per_minute?: number
          comments_enabled?: boolean
          daily_reward_ladder?: number[]
          default_coins_per_episode?: number
          default_free_episodes?: number
          earned_coin_expiry_days?: number
          id?: number
          min_supported_app_version?: string | null
          poster_cdn_domain?: string
          rest_of_series_discount_pct?: number
          social_proof?: NonNullable<Json>
          streak_saver_per_week?: number
          updated_at?: string
          wait_unlock_enabled?: boolean
          wait_unlock_hours?: number
        }
        Relationships: []
      }
      app_settings: {
        Row: {
          accepted_audio_formats: string[]
          accepted_script_formats: string[]
          bucket_name: string
          default_chapter_access: Database["public"]["Enums"]["chapter_access"]
          default_maturity: Database["public"]["Enums"]["maturity"]
          detect_duration_automatically: boolean
          free_chapters_at_start: number
          id: boolean
          max_audio_size_mb: number
          public_cdn_domain: string
          storage_provider: string
          updated_at: string
          updated_by: string | null
        }
        ComputedFields: never
        Insert: {
          accepted_audio_formats?: string[]
          accepted_script_formats?: string[]
          bucket_name?: string
          default_chapter_access?: Database["public"]["Enums"]["chapter_access"]
          default_maturity?: Database["public"]["Enums"]["maturity"]
          detect_duration_automatically?: boolean
          free_chapters_at_start?: number
          id?: boolean
          max_audio_size_mb?: number
          public_cdn_domain?: string
          storage_provider?: string
          updated_at?: string
          updated_by?: string | null
        }
        Update: {
          accepted_audio_formats?: string[]
          accepted_script_formats?: string[]
          bucket_name?: string
          default_chapter_access?: Database["public"]["Enums"]["chapter_access"]
          default_maturity?: Database["public"]["Enums"]["maturity"]
          detect_duration_automatically?: boolean
          free_chapters_at_start?: number
          id?: boolean
          max_audio_size_mb?: number
          public_cdn_domain?: string
          storage_provider?: string
          updated_at?: string
          updated_by?: string | null
        }
        Relationships: []
      }
      book_alerts: {
        Row: {
          book_id: string
          last_sent_at: string
        }
        ComputedFields: never
        Insert: {
          book_id: string
          last_sent_at: string
        }
        Update: {
          book_id?: string
          last_sent_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "book_alerts_book_id_fkey"
            columns: ["book_id"]
            isOneToOne: true
            referencedRelation: "books"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "book_alerts_book_id_fkey"
            columns: ["book_id"]
            isOneToOne: true
            referencedRelation: "books_catalog"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "book_alerts_book_id_fkey"
            columns: ["book_id"]
            isOneToOne: true
            referencedRelation: "chapters_needing_attention"
            referencedColumns: ["book_id"]
          },
        ]
      }
      books: {
        Row: {
          author: string
          cover_file_name: string | null
          cover_height: number | null
          cover_path: string | null
          cover_size_bytes: number | null
          cover_width: number | null
          created_at: string
          default_chapter_access: Database["public"]["Enums"]["chapter_access"]
          genres: string[]
          id: string
          maturity: Database["public"]["Enums"]["maturity"]
          published_at: string | null
          short_description: string | null
          status: Database["public"]["Enums"]["book_status"]
          synopsis: string | null
          title: string
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          author: string
          cover_file_name?: string | null
          cover_height?: number | null
          cover_path?: string | null
          cover_size_bytes?: number | null
          cover_width?: number | null
          created_at?: string
          default_chapter_access?: Database["public"]["Enums"]["chapter_access"]
          genres?: string[]
          id?: string
          maturity?: Database["public"]["Enums"]["maturity"]
          published_at?: string | null
          short_description?: string | null
          status?: Database["public"]["Enums"]["book_status"]
          synopsis?: string | null
          title: string
          updated_at?: string
        }
        Update: {
          author?: string
          cover_file_name?: string | null
          cover_height?: number | null
          cover_path?: string | null
          cover_size_bytes?: number | null
          cover_width?: number | null
          created_at?: string
          default_chapter_access?: Database["public"]["Enums"]["chapter_access"]
          genres?: string[]
          id?: string
          maturity?: Database["public"]["Enums"]["maturity"]
          published_at?: string | null
          short_description?: string | null
          status?: Database["public"]["Enums"]["book_status"]
          synopsis?: string | null
          title?: string
          updated_at?: string
        }
        Relationships: []
      }
      chapter_alerts: {
        Row: {
          book_id: string
          chapter_id: string
          found_at: string
          sent_at: string | null
        }
        ComputedFields: never
        Insert: {
          book_id: string
          chapter_id: string
          found_at?: string
          sent_at?: string | null
        }
        Update: {
          book_id?: string
          chapter_id?: string
          found_at?: string
          sent_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "chapter_alerts_book_id_fkey"
            columns: ["book_id"]
            isOneToOne: false
            referencedRelation: "books"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "chapter_alerts_book_id_fkey"
            columns: ["book_id"]
            isOneToOne: false
            referencedRelation: "books_catalog"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "chapter_alerts_book_id_fkey"
            columns: ["book_id"]
            isOneToOne: false
            referencedRelation: "chapters_needing_attention"
            referencedColumns: ["book_id"]
          },
          {
            foreignKeyName: "chapter_alerts_chapter_id_fkey"
            columns: ["chapter_id"]
            isOneToOne: true
            referencedRelation: "chapters"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "chapter_alerts_chapter_id_fkey"
            columns: ["chapter_id"]
            isOneToOne: true
            referencedRelation: "chapters_catalog"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "chapter_alerts_chapter_id_fkey"
            columns: ["chapter_id"]
            isOneToOne: true
            referencedRelation: "chapters_list"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "chapter_alerts_chapter_id_fkey"
            columns: ["chapter_id"]
            isOneToOne: true
            referencedRelation: "chapters_needing_attention"
            referencedColumns: ["chapter_id"]
          },
        ]
      }
      chapters: {
        Row: {
          access: Database["public"]["Enums"]["chapter_access"]
          audio_duration_seconds: number | null
          audio_duration_source:
            | Database["public"]["Enums"]["duration_source"]
            | null
          audio_file_name: string | null
          audio_path: string | null
          audio_size_bytes: number | null
          book_id: string
          created_at: string
          id: string
          number: number
          script_file_name: string | null
          script_path: string | null
          script_text: string | null
          title: string
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          access?: Database["public"]["Enums"]["chapter_access"]
          audio_duration_seconds?: number | null
          audio_duration_source?:
            | Database["public"]["Enums"]["duration_source"]
            | null
          audio_file_name?: string | null
          audio_path?: string | null
          audio_size_bytes?: number | null
          book_id: string
          created_at?: string
          id?: string
          number: number
          script_file_name?: string | null
          script_path?: string | null
          script_text?: string | null
          title: string
          updated_at?: string
        }
        Update: {
          access?: Database["public"]["Enums"]["chapter_access"]
          audio_duration_seconds?: number | null
          audio_duration_source?:
            | Database["public"]["Enums"]["duration_source"]
            | null
          audio_file_name?: string | null
          audio_path?: string | null
          audio_size_bytes?: number | null
          book_id?: string
          created_at?: string
          id?: string
          number?: number
          script_file_name?: string | null
          script_path?: string | null
          script_text?: string | null
          title?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "chapters_book_id_fkey"
            columns: ["book_id"]
            isOneToOne: false
            referencedRelation: "books"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "chapters_book_id_fkey"
            columns: ["book_id"]
            isOneToOne: false
            referencedRelation: "books_catalog"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "chapters_book_id_fkey"
            columns: ["book_id"]
            isOneToOne: false
            referencedRelation: "chapters_needing_attention"
            referencedColumns: ["book_id"]
          },
        ]
      }
      coin_accounts: {
        Row: {
          auto_unlock: boolean
          created_at: string
          debt: number
          first_top_up_at: string | null
          last_timezone_change_at: string | null
          reward_timezone: string | null
          updated_at: string
          user_id: string
        }
        ComputedFields: never
        Insert: {
          auto_unlock?: boolean
          created_at?: string
          debt?: number
          first_top_up_at?: string | null
          last_timezone_change_at?: string | null
          reward_timezone?: string | null
          updated_at?: string
          user_id: string
        }
        Update: {
          auto_unlock?: boolean
          created_at?: string
          debt?: number
          first_top_up_at?: string | null
          last_timezone_change_at?: string | null
          reward_timezone?: string | null
          updated_at?: string
          user_id?: string
        }
        Relationships: []
      }
      coin_lots: {
        Row: {
          bucket: string
          created_at: string
          expires_at: string | null
          id: string
          original_amount: number
          remaining: number
          source: string
          source_ref: string
          user_id: string
        }
        ComputedFields: never
        Insert: {
          bucket: string
          created_at?: string
          expires_at?: string | null
          id?: string
          original_amount: number
          remaining: number
          source: string
          source_ref: string
          user_id: string
        }
        Update: {
          bucket?: string
          created_at?: string
          expires_at?: string | null
          id?: string
          original_amount?: number
          remaining?: number
          source?: string
          source_ref?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "coin_lots_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "coin_accounts"
            referencedColumns: ["user_id"]
          },
        ]
      }
      coin_packs: {
        Row: {
          badge: string | null
          bonus_coins: number
          coins: number
          created_at: string
          is_active: boolean
          is_first_top_up: boolean
          product_id: string
          sort: number
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          badge?: string | null
          bonus_coins?: number
          coins: number
          created_at?: string
          is_active?: boolean
          is_first_top_up?: boolean
          product_id: string
          sort?: number
          updated_at?: string
        }
        Update: {
          badge?: string | null
          bonus_coins?: number
          coins?: number
          created_at?: string
          is_active?: boolean
          is_first_top_up?: boolean
          product_id?: string
          sort?: number
          updated_at?: string
        }
        Relationships: []
      }
      coin_pending_refunds: {
        Row: {
          received_at: string
          source_ref: string
          user_id: string
        }
        ComputedFields: never
        Insert: {
          received_at?: string
          source_ref: string
          user_id: string
        }
        Update: {
          received_at?: string
          source_ref?: string
          user_id?: string
        }
        Relationships: []
      }
      coin_transactions: {
        Row: {
          amount: number
          balance_after: number
          created_at: string
          episode_id: string | null
          id: string
          kind: string
          lot_id: string | null
          note: string | null
          series_id: string | null
          user_id: string
        }
        ComputedFields: never
        Insert: {
          amount: number
          balance_after: number
          created_at?: string
          episode_id?: string | null
          id?: string
          kind: string
          lot_id?: string | null
          note?: string | null
          series_id?: string | null
          user_id: string
        }
        Update: {
          amount?: number
          balance_after?: number
          created_at?: string
          episode_id?: string | null
          id?: string
          kind?: string
          lot_id?: string | null
          note?: string | null
          series_id?: string | null
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "coin_transactions_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "coin_accounts"
            referencedColumns: ["user_id"]
          },
        ]
      }
      comment_likes: {
        Row: {
          comment_id: string
          created_at: string
          user_id: string
        }
        ComputedFields: never
        Insert: {
          comment_id: string
          created_at?: string
          user_id: string
        }
        Update: {
          comment_id?: string
          created_at?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "comment_likes_comment_id_fkey"
            columns: ["comment_id"]
            isOneToOne: false
            referencedRelation: "comments"
            referencedColumns: ["id"]
          },
        ]
      }
      comment_reports: {
        Row: {
          comment_id: string
          created_at: string
          handled_at: string | null
          handled_by: string | null
          id: string
          reason: string
          reporter_id: string
          status: string
        }
        ComputedFields: never
        Insert: {
          comment_id: string
          created_at?: string
          handled_at?: string | null
          handled_by?: string | null
          id?: string
          reason: string
          reporter_id: string
          status?: string
        }
        Update: {
          comment_id?: string
          created_at?: string
          handled_at?: string | null
          handled_by?: string | null
          id?: string
          reason?: string
          reporter_id?: string
          status?: string
        }
        Relationships: [
          {
            foreignKeyName: "comment_reports_comment_id_fkey"
            columns: ["comment_id"]
            isOneToOne: false
            referencedRelation: "comments"
            referencedColumns: ["id"]
          },
        ]
      }
      commenters: {
        Row: {
          created_at: string
          display_name: string
          suspended_until: string | null
          updated_at: string
          user_id: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          display_name: string
          suspended_until?: string | null
          updated_at?: string
          user_id: string
        }
        Update: {
          created_at?: string
          display_name?: string
          suspended_until?: string | null
          updated_at?: string
          user_id?: string
        }
        Relationships: []
      }
      comments: {
        Row: {
          body: string
          created_at: string
          episode_id: string
          id: string
          like_count: number
          parent_id: string | null
          reply_count: number
          report_count: number
          series_id: string
          status: string
          user_id: string
        }
        ComputedFields: never
        Insert: {
          body: string
          created_at?: string
          episode_id: string
          id?: string
          like_count?: number
          parent_id?: string | null
          reply_count?: number
          report_count?: number
          series_id: string
          status?: string
          user_id: string
        }
        Update: {
          body?: string
          created_at?: string
          episode_id?: string
          id?: string
          like_count?: number
          parent_id?: string | null
          reply_count?: number
          report_count?: number
          series_id?: string
          status?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "comments_episode_id_series_id_fkey"
            columns: ["episode_id", "series_id"]
            isOneToOne: false
            referencedRelation: "episodes"
            referencedColumns: ["id", "series_id"]
          },
          {
            foreignKeyName: "comments_episode_id_series_id_fkey"
            columns: ["episode_id", "series_id"]
            isOneToOne: false
            referencedRelation: "episodes_catalog"
            referencedColumns: ["id", "series_id"]
          },
          {
            foreignKeyName: "comments_parent_id_fkey"
            columns: ["parent_id"]
            isOneToOne: false
            referencedRelation: "comments"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "comments_series_id_fkey"
            columns: ["series_id"]
            isOneToOne: false
            referencedRelation: "series"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "comments_series_id_fkey"
            columns: ["series_id"]
            isOneToOne: false
            referencedRelation: "series_catalog"
            referencedColumns: ["id"]
          },
        ]
      }
      daily_checkins: {
        Row: {
          coins: number
          created_at: string
          local_date: string
          streak_day: number
          used_streak_saver: boolean
          user_id: string
        }
        ComputedFields: never
        Insert: {
          coins: number
          created_at?: string
          local_date: string
          streak_day: number
          used_streak_saver?: boolean
          user_id: string
        }
        Update: {
          coins?: number
          created_at?: string
          local_date?: string
          streak_day?: number
          used_streak_saver?: boolean
          user_id?: string
        }
        Relationships: []
      }
      entitlements: {
        Row: {
          entitlement: string
          environment: string | null
          expires_at: string | null
          product_id: string | null
          store: string | null
          synced_at: string
          user_id: string
        }
        ComputedFields: never
        Insert: {
          entitlement: string
          environment?: string | null
          expires_at?: string | null
          product_id?: string | null
          store?: string | null
          synced_at?: string
          user_id: string
        }
        Update: {
          entitlement?: string
          environment?: string | null
          expires_at?: string | null
          product_id?: string | null
          store?: string | null
          synced_at?: string
          user_id?: string
        }
        Relationships: []
      }
      episode_alerts: {
        Row: {
          episode_id: string
          found_at: string
          sent_at: string | null
          series_id: string
        }
        ComputedFields: never
        Insert: {
          episode_id: string
          found_at?: string
          sent_at?: string | null
          series_id: string
        }
        Update: {
          episode_id?: string
          found_at?: string
          sent_at?: string | null
          series_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "episode_alerts_episode_id_series_id_fkey"
            columns: ["episode_id", "series_id"]
            isOneToOne: false
            referencedRelation: "episodes"
            referencedColumns: ["id", "series_id"]
          },
          {
            foreignKeyName: "episode_alerts_episode_id_series_id_fkey"
            columns: ["episode_id", "series_id"]
            isOneToOne: false
            referencedRelation: "episodes_catalog"
            referencedColumns: ["id", "series_id"]
          },
        ]
      }
      episode_comment_counts: {
        Row: {
          episode_id: string
          visible_count: number
        }
        ComputedFields: never
        Insert: {
          episode_id: string
          visible_count?: number
        }
        Update: {
          episode_id?: string
          visible_count?: number
        }
        Relationships: [
          {
            foreignKeyName: "episode_comment_counts_episode_id_fkey"
            columns: ["episode_id"]
            isOneToOne: true
            referencedRelation: "episodes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "episode_comment_counts_episode_id_fkey"
            columns: ["episode_id"]
            isOneToOne: true
            referencedRelation: "episodes_catalog"
            referencedColumns: ["id"]
          },
        ]
      }
      episode_like_counts: {
        Row: {
          episode_id: string
          like_count: number
        }
        ComputedFields: never
        Insert: {
          episode_id: string
          like_count?: number
        }
        Update: {
          episode_id?: string
          like_count?: number
        }
        Relationships: [
          {
            foreignKeyName: "episode_like_counts_episode_id_fkey"
            columns: ["episode_id"]
            isOneToOne: true
            referencedRelation: "episodes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "episode_like_counts_episode_id_fkey"
            columns: ["episode_id"]
            isOneToOne: true
            referencedRelation: "episodes_catalog"
            referencedColumns: ["id"]
          },
        ]
      }
      episode_likes: {
        Row: {
          created_at: string
          episode_id: string
          series_id: string
          user_id: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          episode_id: string
          series_id: string
          user_id?: string
        }
        Update: {
          created_at?: string
          episode_id?: string
          series_id?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "episode_likes_episode_id_series_id_fkey"
            columns: ["episode_id", "series_id"]
            isOneToOne: false
            referencedRelation: "episodes"
            referencedColumns: ["id", "series_id"]
          },
          {
            foreignKeyName: "episode_likes_episode_id_series_id_fkey"
            columns: ["episode_id", "series_id"]
            isOneToOne: false
            referencedRelation: "episodes_catalog"
            referencedColumns: ["id", "series_id"]
          },
          {
            foreignKeyName: "episode_likes_series_id_fkey"
            columns: ["series_id"]
            isOneToOne: false
            referencedRelation: "series"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "episode_likes_series_id_fkey"
            columns: ["series_id"]
            isOneToOne: false
            referencedRelation: "series_catalog"
            referencedColumns: ["id"]
          },
        ]
      }
      episode_unlocks: {
        Row: {
          coins_spent: number
          created_at: string
          episode_id: string
          series_id: string
          source: string
          user_id: string
        }
        ComputedFields: never
        Insert: {
          coins_spent?: number
          created_at?: string
          episode_id: string
          series_id: string
          source: string
          user_id: string
        }
        Update: {
          coins_spent?: number
          created_at?: string
          episode_id?: string
          series_id?: string
          source?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "episode_unlocks_episode_id_series_id_fkey"
            columns: ["episode_id", "series_id"]
            isOneToOne: false
            referencedRelation: "episodes"
            referencedColumns: ["id", "series_id"]
          },
          {
            foreignKeyName: "episode_unlocks_episode_id_series_id_fkey"
            columns: ["episode_id", "series_id"]
            isOneToOne: false
            referencedRelation: "episodes_catalog"
            referencedColumns: ["id", "series_id"]
          },
        ]
      }
      episodes: {
        Row: {
          access: string
          created_at: string
          id: string
          number: number
          pending_video_asset_id: string | null
          publish_at: string | null
          series_id: string
          title: string | null
          updated_at: string
          video_asset_id: string | null
        }
        ComputedFields: never
        Insert: {
          access: string
          created_at?: string
          id?: string
          number: number
          pending_video_asset_id?: string | null
          publish_at?: string | null
          series_id: string
          title?: string | null
          updated_at?: string
          video_asset_id?: string | null
        }
        Update: {
          access?: string
          created_at?: string
          id?: string
          number?: number
          pending_video_asset_id?: string | null
          publish_at?: string | null
          series_id?: string
          title?: string | null
          updated_at?: string
          video_asset_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "episodes_pending_video_asset_id_fkey"
            columns: ["pending_video_asset_id"]
            isOneToOne: false
            referencedRelation: "video_assets"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "episodes_series_id_fkey"
            columns: ["series_id"]
            isOneToOne: false
            referencedRelation: "series"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "episodes_series_id_fkey"
            columns: ["series_id"]
            isOneToOne: false
            referencedRelation: "series_catalog"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "episodes_video_asset_id_fkey"
            columns: ["video_asset_id"]
            isOneToOne: false
            referencedRelation: "video_assets"
            referencedColumns: ["id"]
          },
        ]
      }
      follows: {
        Row: {
          created_at: string
          series_id: string
          user_id: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          series_id: string
          user_id?: string
        }
        Update: {
          created_at?: string
          series_id?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "follows_series_id_fkey"
            columns: ["series_id"]
            isOneToOne: false
            referencedRelation: "series"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "follows_series_id_fkey"
            columns: ["series_id"]
            isOneToOne: false
            referencedRelation: "series_catalog"
            referencedColumns: ["id"]
          },
        ]
      }
      library_items: {
        Row: {
          book_id: string
          created_at: string
          id: string
          user_id: string
        }
        ComputedFields: never
        Insert: {
          book_id: string
          created_at?: string
          id?: string
          user_id?: string
        }
        Update: {
          book_id?: string
          created_at?: string
          id?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "library_items_book_id_fkey"
            columns: ["book_id"]
            isOneToOne: false
            referencedRelation: "books"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "library_items_book_id_fkey"
            columns: ["book_id"]
            isOneToOne: false
            referencedRelation: "books_catalog"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "library_items_book_id_fkey"
            columns: ["book_id"]
            isOneToOne: false
            referencedRelation: "chapters_needing_attention"
            referencedColumns: ["book_id"]
          },
        ]
      }
      push_tickets: {
        Row: {
          created_at: string
          id: string
          token: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          id: string
          token: string
        }
        Update: {
          created_at?: string
          id?: string
          token?: string
        }
        Relationships: []
      }
      push_tokens: {
        Row: {
          created_at: string
          id: string
          platform: string
          token: string
          updated_at: string
          user_id: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          id?: string
          platform?: string
          token: string
          updated_at?: string
          user_id?: string
        }
        Update: {
          created_at?: string
          id?: string
          platform?: string
          token?: string
          updated_at?: string
          user_id?: string
        }
        Relationships: []
      }
      reading_positions: {
        Row: {
          audio_ms: number | null
          book_id: string
          chapter_id: string
          id: string
          last_mode: string
          text_offset: number | null
          updated_at: string
          user_id: string
        }
        ComputedFields: never
        Insert: {
          audio_ms?: number | null
          book_id: string
          chapter_id: string
          id?: string
          last_mode: string
          text_offset?: number | null
          updated_at?: string
          user_id?: string
        }
        Update: {
          audio_ms?: number | null
          book_id?: string
          chapter_id?: string
          id?: string
          last_mode?: string
          text_offset?: number | null
          updated_at?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "reading_positions_book_id_fkey"
            columns: ["book_id"]
            isOneToOne: false
            referencedRelation: "books"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "reading_positions_book_id_fkey"
            columns: ["book_id"]
            isOneToOne: false
            referencedRelation: "books_catalog"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "reading_positions_book_id_fkey"
            columns: ["book_id"]
            isOneToOne: false
            referencedRelation: "chapters_needing_attention"
            referencedColumns: ["book_id"]
          },
          {
            foreignKeyName: "reading_positions_chapter_id_fkey"
            columns: ["chapter_id"]
            isOneToOne: false
            referencedRelation: "chapters"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "reading_positions_chapter_id_fkey"
            columns: ["chapter_id"]
            isOneToOne: false
            referencedRelation: "chapters_catalog"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "reading_positions_chapter_id_fkey"
            columns: ["chapter_id"]
            isOneToOne: false
            referencedRelation: "chapters_list"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "reading_positions_chapter_id_fkey"
            columns: ["chapter_id"]
            isOneToOne: false
            referencedRelation: "chapters_needing_attention"
            referencedColumns: ["chapter_id"]
          },
        ]
      }
      reward_tasks: {
        Row: {
          cadence: string
          coins: number
          description: string
          is_active: boolean
          label: string
          rule: NonNullable<Json>
          slug: string
          sort: number
        }
        ComputedFields: never
        Insert: {
          cadence: string
          coins: number
          description?: string
          is_active?: boolean
          label: string
          rule: NonNullable<Json>
          slug: string
          sort?: number
        }
        Update: {
          cadence?: string
          coins?: number
          description?: string
          is_active?: boolean
          label?: string
          rule?: NonNullable<Json>
          slug?: string
          sort?: number
        }
        Relationships: []
      }
      series: {
        Row: {
          audio_language: string | null
          coins_per_episode: number
          created_at: string
          feature_rank: number | null
          free_episode_count: number
          id: string
          is_dubbed: boolean
          logline: string | null
          maturity: Database["public"]["Enums"]["maturity"]
          original_language: string | null
          poster_height: number | null
          poster_path: string | null
          poster_width: number | null
          production_type: string | null
          published_at: string | null
          release_status: string
          slug: string
          status: Database["public"]["Enums"]["book_status"]
          synopsis: string | null
          title: string
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          audio_language?: string | null
          coins_per_episode: number
          created_at?: string
          feature_rank?: number | null
          free_episode_count: number
          id?: string
          is_dubbed?: boolean
          logline?: string | null
          maturity?: Database["public"]["Enums"]["maturity"]
          original_language?: string | null
          poster_height?: number | null
          poster_path?: string | null
          poster_width?: number | null
          production_type?: string | null
          published_at?: string | null
          release_status?: string
          slug: string
          status?: Database["public"]["Enums"]["book_status"]
          synopsis?: string | null
          title: string
          updated_at?: string
        }
        Update: {
          audio_language?: string | null
          coins_per_episode?: number
          created_at?: string
          feature_rank?: number | null
          free_episode_count?: number
          id?: string
          is_dubbed?: boolean
          logline?: string | null
          maturity?: Database["public"]["Enums"]["maturity"]
          original_language?: string | null
          poster_height?: number | null
          poster_path?: string | null
          poster_width?: number | null
          production_type?: string | null
          published_at?: string | null
          release_status?: string
          slug?: string
          status?: Database["public"]["Enums"]["book_status"]
          synopsis?: string | null
          title?: string
          updated_at?: string
        }
        Relationships: []
      }
      series_alerts: {
        Row: {
          last_sent_at: string
          series_id: string
        }
        ComputedFields: never
        Insert: {
          last_sent_at: string
          series_id: string
        }
        Update: {
          last_sent_at?: string
          series_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "series_alerts_series_id_fkey"
            columns: ["series_id"]
            isOneToOne: true
            referencedRelation: "series"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "series_alerts_series_id_fkey"
            columns: ["series_id"]
            isOneToOne: true
            referencedRelation: "series_catalog"
            referencedColumns: ["id"]
          },
        ]
      }
      series_stats: {
        Row: {
          completions_7d: number
          follows_total: number
          rank_24h: number | null
          rank_in_main_tag_24h: number | null
          series_id: string
          updated_at: string
          viewers_24h: number
          viewers_7d: number
        }
        ComputedFields: never
        Insert: {
          completions_7d?: number
          follows_total?: number
          rank_24h?: number | null
          rank_in_main_tag_24h?: number | null
          series_id: string
          updated_at?: string
          viewers_24h?: number
          viewers_7d?: number
        }
        Update: {
          completions_7d?: number
          follows_total?: number
          rank_24h?: number | null
          rank_in_main_tag_24h?: number | null
          series_id?: string
          updated_at?: string
          viewers_24h?: number
          viewers_7d?: number
        }
        Relationships: [
          {
            foreignKeyName: "series_stats_series_id_fkey"
            columns: ["series_id"]
            isOneToOne: true
            referencedRelation: "series"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "series_stats_series_id_fkey"
            columns: ["series_id"]
            isOneToOne: true
            referencedRelation: "series_catalog"
            referencedColumns: ["id"]
          },
        ]
      }
      series_tags: {
        Row: {
          position: number
          series_id: string
          tag_id: string
        }
        ComputedFields: never
        Insert: {
          position: number
          series_id: string
          tag_id: string
        }
        Update: {
          position?: number
          series_id?: string
          tag_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "series_tags_series_id_fkey"
            columns: ["series_id"]
            isOneToOne: false
            referencedRelation: "series"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "series_tags_series_id_fkey"
            columns: ["series_id"]
            isOneToOne: false
            referencedRelation: "series_catalog"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "series_tags_tag_id_fkey"
            columns: ["tag_id"]
            isOneToOne: false
            referencedRelation: "tags"
            referencedColumns: ["id"]
          },
        ]
      }
      tags: {
        Row: {
          created_at: string
          id: string
          is_active: boolean
          kind: string
          label: string
          slug: string
          sort: number
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          id?: string
          is_active?: boolean
          kind: string
          label: string
          slug: string
          sort?: number
          updated_at?: string
        }
        Update: {
          created_at?: string
          id?: string
          is_active?: boolean
          kind?: string
          label?: string
          slug?: string
          sort?: number
          updated_at?: string
        }
        Relationships: []
      }
      task_claims: {
        Row: {
          coins: number
          created_at: string
          period_key: string
          task_slug: string
          user_id: string
        }
        ComputedFields: never
        Insert: {
          coins: number
          created_at?: string
          period_key: string
          task_slug: string
          user_id: string
        }
        Update: {
          coins?: number
          created_at?: string
          period_key?: string
          task_slug?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "task_claims_task_slug_fkey"
            columns: ["task_slug"]
            isOneToOne: false
            referencedRelation: "reward_tasks"
            referencedColumns: ["slug"]
          },
        ]
      }
      unlocks: {
        Row: {
          chapter_id: string
          created_at: string
          id: string
          source: string
          user_id: string
        }
        ComputedFields: never
        Insert: {
          chapter_id: string
          created_at?: string
          id?: string
          source: string
          user_id?: string
        }
        Update: {
          chapter_id?: string
          created_at?: string
          id?: string
          source?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "unlocks_chapter_id_fkey"
            columns: ["chapter_id"]
            isOneToOne: false
            referencedRelation: "chapters"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "unlocks_chapter_id_fkey"
            columns: ["chapter_id"]
            isOneToOne: false
            referencedRelation: "chapters_catalog"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "unlocks_chapter_id_fkey"
            columns: ["chapter_id"]
            isOneToOne: false
            referencedRelation: "chapters_list"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "unlocks_chapter_id_fkey"
            columns: ["chapter_id"]
            isOneToOne: false
            referencedRelation: "chapters_needing_attention"
            referencedColumns: ["chapter_id"]
          },
        ]
      }
      video_assets: {
        Row: {
          caption_languages: string[]
          created_at: string
          created_by: string | null
          delete_after: string | null
          download_status: string
          duration_seconds: number | null
          error_reason: string | null
          height: number | null
          id: string
          provider: string
          provider_asset_id: string
          provider_playback_id: string | null
          size_bytes: number | null
          status: string
          thumbnail_seconds: number
          updated_at: string
          width: number | null
        }
        ComputedFields: never
        Insert: {
          caption_languages?: string[]
          created_at?: string
          created_by?: string | null
          delete_after?: string | null
          download_status?: string
          duration_seconds?: number | null
          error_reason?: string | null
          height?: number | null
          id?: string
          provider: string
          provider_asset_id: string
          provider_playback_id?: string | null
          size_bytes?: number | null
          status?: string
          thumbnail_seconds?: number
          updated_at?: string
          width?: number | null
        }
        Update: {
          caption_languages?: string[]
          created_at?: string
          created_by?: string | null
          delete_after?: string | null
          download_status?: string
          duration_seconds?: number | null
          error_reason?: string | null
          height?: number | null
          id?: string
          provider?: string
          provider_asset_id?: string
          provider_playback_id?: string | null
          size_bytes?: number | null
          status?: string
          thumbnail_seconds?: number
          updated_at?: string
          width?: number | null
        }
        Relationships: []
      }
      viewer_blocks: {
        Row: {
          blocked_id: string
          blocker_id: string
          created_at: string
          id: string
        }
        ComputedFields: never
        Insert: {
          blocked_id: string
          blocker_id: string
          created_at?: string
          id?: string
        }
        Update: {
          blocked_id?: string
          blocker_id?: string
          created_at?: string
          id?: string
        }
        Relationships: []
      }
      viewer_profiles: {
        Row: {
          created_at: string
          taste_tag_ids: string[]
          updated_at: string
          user_id: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          taste_tag_ids?: string[]
          updated_at?: string
          user_id?: string
        }
        Update: {
          created_at?: string
          taste_tag_ids?: string[]
          updated_at?: string
          user_id?: string
        }
        Relationships: []
      }
      watch_progress: {
        Row: {
          completed: boolean
          created_at: string
          duration_seconds: number | null
          episode_id: string
          position_seconds: number
          series_id: string
          updated_at: string
          user_id: string
        }
        ComputedFields: never
        Insert: {
          completed?: boolean
          created_at?: string
          duration_seconds?: number | null
          episode_id: string
          position_seconds: number
          series_id: string
          updated_at?: string
          user_id?: string
        }
        Update: {
          completed?: boolean
          created_at?: string
          duration_seconds?: number | null
          episode_id?: string
          position_seconds?: number
          series_id?: string
          updated_at?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "watch_progress_episode_id_series_id_fkey"
            columns: ["episode_id", "series_id"]
            isOneToOne: false
            referencedRelation: "episodes"
            referencedColumns: ["id", "series_id"]
          },
          {
            foreignKeyName: "watch_progress_episode_id_series_id_fkey"
            columns: ["episode_id", "series_id"]
            isOneToOne: false
            referencedRelation: "episodes_catalog"
            referencedColumns: ["id", "series_id"]
          },
          {
            foreignKeyName: "watch_progress_series_id_fkey"
            columns: ["series_id"]
            isOneToOne: false
            referencedRelation: "series"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "watch_progress_series_id_fkey"
            columns: ["series_id"]
            isOneToOne: false
            referencedRelation: "series_catalog"
            referencedColumns: ["id"]
          },
        ]
      }
    }
    Views: {
      books_catalog: {
        Row: {
          audio_count: number | null
          author: string | null
          chapter_count: number | null
          cover_height: number | null
          cover_path: string | null
          cover_width: number | null
          created_at: string | null
          default_chapter_access:
            | Database["public"]["Enums"]["chapter_access"]
            | null
          free_chapter_count: number | null
          genres: string[] | null
          id: string | null
          maturity: Database["public"]["Enums"]["maturity"] | null
          published_at: string | null
          short_description: string | null
          synopsis: string | null
          title: string | null
          total_duration_seconds: number | null
          updated_at: string | null
        }
        ComputedFields: never
        Relationships: []
      }
      chapters_catalog: {
        Row: {
          access: Database["public"]["Enums"]["chapter_access"] | null
          audio_duration_seconds: number | null
          audio_duration_source:
            | Database["public"]["Enums"]["duration_source"]
            | null
          audio_size_bytes: number | null
          book_id: string | null
          created_at: string | null
          has_audio: boolean | null
          has_text: boolean | null
          id: string | null
          number: number | null
          text_bytes: number | null
          title: string | null
          updated_at: string | null
        }
        ComputedFields: never
        Relationships: [
          {
            foreignKeyName: "chapters_book_id_fkey"
            columns: ["book_id"]
            isOneToOne: false
            referencedRelation: "books"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "chapters_book_id_fkey"
            columns: ["book_id"]
            isOneToOne: false
            referencedRelation: "books_catalog"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "chapters_book_id_fkey"
            columns: ["book_id"]
            isOneToOne: false
            referencedRelation: "chapters_needing_attention"
            referencedColumns: ["book_id"]
          },
        ]
      }
      chapters_list: {
        Row: {
          access: Database["public"]["Enums"]["chapter_access"] | null
          audio_duration_seconds: number | null
          audio_duration_source:
            | Database["public"]["Enums"]["duration_source"]
            | null
          audio_file_name: string | null
          audio_path: string | null
          audio_size_bytes: number | null
          book_id: string | null
          created_at: string | null
          has_script: boolean | null
          id: string | null
          number: number | null
          script_file_name: string | null
          script_path: string | null
          script_word_count: number | null
          title: string | null
          updated_at: string | null
        }
        ComputedFields: never
        Insert: {
          access?: Database["public"]["Enums"]["chapter_access"] | null
          audio_duration_seconds?: number | null
          audio_duration_source?:
            | Database["public"]["Enums"]["duration_source"]
            | null
          audio_file_name?: string | null
          audio_path?: string | null
          audio_size_bytes?: number | null
          book_id?: string | null
          created_at?: string | null
          has_script?: never
          id?: string | null
          number?: number | null
          script_file_name?: string | null
          script_path?: string | null
          script_word_count?: never
          title?: string | null
          updated_at?: string | null
        }
        Update: {
          access?: Database["public"]["Enums"]["chapter_access"] | null
          audio_duration_seconds?: number | null
          audio_duration_source?:
            | Database["public"]["Enums"]["duration_source"]
            | null
          audio_file_name?: string | null
          audio_path?: string | null
          audio_size_bytes?: number | null
          book_id?: string | null
          created_at?: string | null
          has_script?: never
          id?: string | null
          number?: number | null
          script_file_name?: string | null
          script_path?: string | null
          script_word_count?: never
          title?: string | null
          updated_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "chapters_book_id_fkey"
            columns: ["book_id"]
            isOneToOne: false
            referencedRelation: "books"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "chapters_book_id_fkey"
            columns: ["book_id"]
            isOneToOne: false
            referencedRelation: "books_catalog"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "chapters_book_id_fkey"
            columns: ["book_id"]
            isOneToOne: false
            referencedRelation: "chapters_needing_attention"
            referencedColumns: ["book_id"]
          },
        ]
      }
      chapters_needing_attention: {
        Row: {
          book_id: string | null
          book_title: string | null
          chapter_id: string | null
          chapter_number: number | null
          chapter_title: string | null
          missing: string | null
        }
        ComputedFields: never
        Relationships: []
      }
      episodes_catalog: {
        Row: {
          access: string | null
          comment_count: number | null
          duration_seconds: number | null
          has_captions: boolean | null
          id: string | null
          like_count: number | null
          number: number | null
          published_at: string | null
          series_id: string | null
          thumbnail_seconds: number | null
          title: string | null
        }
        ComputedFields: never
        Relationships: [
          {
            foreignKeyName: "episodes_series_id_fkey"
            columns: ["series_id"]
            isOneToOne: false
            referencedRelation: "series"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "episodes_series_id_fkey"
            columns: ["series_id"]
            isOneToOne: false
            referencedRelation: "series_catalog"
            referencedColumns: ["id"]
          },
        ]
      }
      series_catalog: {
        Row: {
          audio_language: string | null
          coins_per_episode: number | null
          created_at: string | null
          episode_count: number | null
          feature_rank: number | null
          free_episode_count: number | null
          id: string | null
          is_dubbed: boolean | null
          latest_episode_at: string | null
          logline: string | null
          maturity: Database["public"]["Enums"]["maturity"] | null
          original_language: string | null
          poster_height: number | null
          poster_path: string | null
          poster_width: number | null
          published_at: string | null
          release_status: string | null
          slug: string | null
          synopsis: string | null
          tags: Json | null
          title: string | null
          updated_at: string | null
        }
        ComputedFields: never
        Relationships: []
      }
    }
    Functions: {
      admin_adjust_coins: {
        Args: {
          p_amount: number
          p_bucket: string
          p_reason: string
          p_user_id: string
        }
        Returns: Json
      }
      admin_lift_suspension: { Args: { p_user_id: string }; Returns: Json }
      admin_moderation_queue: {
        Args: { p_status?: string }
        Returns: {
          author_id: string
          author_name: string
          body: string
          comment_id: string
          created_at: string
          decided_at: string
          episode_id: string
          episode_number: number
          reasons: Json
          report_id: string
          reported_at: string
          reports: number
          series_id: string
          series_title: string
          status: string
          suspended_until: string
        }[]
      }
      admin_resolve_report: {
        Args: { p_action: string; p_report_id: string; p_suspend_days?: number }
        Returns: Json
      }
      admin_restore_comment: { Args: { p_comment_id: string }; Returns: Json }
      admin_viewer_comments: {
        Args: { p_cursor?: string; p_limit?: number; p_user_id: string }
        Returns: {
          body: string
          comment_id: string
          created_at: string
          cursor: string
          display_name: string
          episode_id: string
          episode_number: number
          like_count: number
          report_count: number
          series_id: string
          series_title: string
          status: string
          suspended_until: string
        }[]
      }
      admin_viewer_summary: { Args: { p_user_id: string }; Returns: Json }
      block_viewer: { Args: { p_comment_id: string }; Returns: Json }
      blocked_viewers: {
        Args: Record<PropertyKey, never>
        Returns: {
          block_id: string
          created_at: string
          display_name: string
          initials: string
        }[]
      }
      can_play_audio: { Args: { object_name: string }; Returns: boolean }
      can_watch_episode: { Args: { p_episode_id: string }; Returns: string }
      claim_daily_reward: { Args: { p_timezone: string }; Returns: Json }
      claim_task: { Args: { p_slug: string }; Returns: Json }
      claim_wait_unlock: { Args: { p_episode_id: string }; Returns: Json }
      clerk_user_id: { Args: Record<PropertyKey, never>; Returns: string }
      coin_balance: { Args: { p_user_id: string }; Returns: Json }
      coin_history: {
        Args: { p_before?: string; p_limit?: number }
        Returns: {
          amount: number
          balance_after: number
          created_at: string
          episode_id: string
          id: string
          kind: string
          note: string
          series_id: string
        }[]
      }
      coin_summary: { Args: Record<PropertyKey, never>; Returns: Json }
      comment_checked_text: { Args: { p_text: string }; Returns: string }
      comment_cursor: {
        Args: { p_created_at: string; p_id: string; p_like_count: number }
        Returns: string
      }
      comment_cursor_parts: {
        Args: { p_cursor: string }
        Returns: Record<string, unknown>
      }
      comment_initials: { Args: { p_name: string }; Returns: string }
      comment_open_to: {
        Args: { p_comment_id: string; p_user_id: string }
        Returns: boolean
      }
      comment_replies: {
        Args: { p_comment_id: string; p_cursor?: string; p_limit?: number }
        Returns: {
          body: string
          created_at: string
          cursor: string
          display_name: string
          id: string
          initials: string
          is_mine: boolean
          like_count: number
          liked_by_me: boolean
          reply_count: number
        }[]
      }
      comment_rows: {
        Args: { p_ids: string[]; p_user_id: string }
        Returns: {
          body: string
          created_at: string
          cursor: string
          display_name: string
          id: string
          initials: string
          is_mine: boolean
          like_count: number
          liked_by_me: boolean
          reply_count: number
        }[]
      }
      comment_text_refused: {
        Args: { p_is_name: boolean; p_text: string; p_user_id: string }
        Returns: boolean
      }
      commenter_status: { Args: Record<PropertyKey, never>; Returns: Json }
      comments_feed: {
        Args: {
          p_cursor?: string
          p_episode_id: string
          p_limit?: number
          p_sort?: string
        }
        Returns: {
          body: string
          created_at: string
          cursor: string
          display_name: string
          id: string
          initials: string
          is_mine: boolean
          like_count: number
          liked_by_me: boolean
          reply_count: number
        }[]
      }
      compute_series_stats: {
        Args: Record<PropertyKey, never>
        Returns: number
      }
      continue_watching: {
        Args: { p_limit?: number }
        Returns: {
          episode_id: string
          episode_number: number
          last_episode_id: string
          last_episode_number: number
          position_seconds: number
          series_id: string
          updated_at: string
        }[]
      }
      credit_coin_purchase: {
        Args: {
          p_product_id: string
          p_transaction_id: string
          p_user_id: string
        }
        Returns: Json
      }
      credit_coins: {
        Args: {
          p_amount: number
          p_bucket: string
          p_expires_at: string
          p_source: string
          p_source_ref: string
          p_user_id: string
        }
        Returns: string
      }
      daily_reward_status: { Args: { p_timezone: string }; Returns: Json }
      delete_comment: { Args: { p_comment_id: string }; Returns: Json }
      delete_viewer_rows: { Args: { p_user_id: string }; Returns: Json }
      episode_watch_state: {
        Args: { p_episode_id: string; p_user_id: string }
        Returns: string
      }
      expire_earned_coins: { Args: Record<PropertyKey, never>; Returns: Json }
      has_active_plan: { Args: Record<PropertyKey, never>; Returns: boolean }
      is_admin: { Args: Record<PropertyKey, never>; Returns: boolean }
      lock_comment: { Args: { p_comment_id: string }; Returns: undefined }
      merge_guest_progress: { Args: { p_rows: Json }; Returns: Json }
      notify_due_books: {
        Args: Record<PropertyKey, never>
        Returns: {
          book_id: string
          chapters: Json
          title: string
          tokens: string[]
        }[]
      }
      notify_due_series: {
        Args: Record<PropertyKey, never>
        Returns: {
          episodes: Json
          series_id: string
          title: string
          tokens: string[]
        }[]
      }
      notify_find_new_chapters: {
        Args: Record<PropertyKey, never>
        Returns: number
      }
      notify_find_new_episodes: {
        Args: Record<PropertyKey, never>
        Returns: number
      }
      notify_mark_episodes_sent: {
        Args: { p_episode_ids: string[]; p_sent: boolean; p_series_id: string }
        Returns: undefined
      }
      notify_mark_sent: {
        Args: { p_book_id: string; p_chapter_ids: string[]; p_sent: boolean }
        Returns: undefined
      }
      playback_grants: {
        Args: { p_episode_ids: string[]; p_user_id: string }
        Returns: {
          access: string
          caption_languages: string[]
          episode_id: string
          provider: string
          provider_asset_id: string
          thumbnail_seconds: number
          video_asset_id: string
        }[]
      }
      post_comment: {
        Args: { p_body: string; p_episode_id: string; p_parent_id: string }
        Returns: Json
      }
      reader_config: { Args: Record<PropertyKey, never>; Returns: Json }
      reader_settings: {
        Args: Record<PropertyKey, never>
        Returns: {
          default_chapter_access: Database["public"]["Enums"]["chapter_access"]
          free_chapters_at_start: number
          public_cdn_domain: string
        }[]
      }
      refund_coin_purchase: {
        Args: { p_transaction_id: string; p_user_id: string }
        Returns: Json
      }
      report_comment: {
        Args: { p_comment_id: string; p_reason: string }
        Returns: Json
      }
      set_auto_unlock: { Args: { p_on: boolean }; Returns: Json }
      set_comment_like: {
        Args: { p_comment_id: string; p_on: boolean }
        Returns: Json
      }
      set_display_name: { Args: { p_name: string }; Returns: Json }
      set_push_token: {
        Args: { p_enabled: boolean; p_platform?: string; p_token: string }
        Returns: undefined
      }
      spend_coins: {
        Args: { p_amount: number; p_bucket?: string; p_user_id: string }
        Returns: undefined
      }
      task_status: {
        Args: Record<PropertyKey, never>
        Returns: {
          cadence: string
          claimed: boolean
          coins: number
          description: string
          label: string
          progress: number
          slug: string
          target: number
        }[]
      }
      unblock_viewer: { Args: { p_block_id: string }; Returns: Json }
      unlock_episode: {
        Args: { p_episode_id: string; p_expected_price: number }
        Returns: Json
      }
      unlock_quote: { Args: { p_episode_id: string }; Returns: Json }
      unlock_rest_of_series: {
        Args: { p_expected_price: number; p_series_id: string }
        Returns: Json
      }
      wait_unlock_status: { Args: { p_series_id: string }; Returns: number }
    }
    Enums: {
      book_status: "draft" | "published"
      chapter_access: "free" | "locked"
      duration_source: "detected" | "manual"
      maturity: "general" | "mature_17"
    }
    CompositeTypes: {
      [_ in never]: never
    }
  }
}

type DatabaseWithoutInternals = Omit<Database, "__InternalSupabase">

type DefaultSchema = DatabaseWithoutInternals[Extract<keyof Database, "public">]

export type Tables<
  DefaultSchemaTableNameOrOptions extends
    | keyof (DefaultSchema["Tables"] & DefaultSchema["Views"])
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
        DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
      DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])[TableName] extends {
      Row: infer R
    }
    ? R
    : never
  : DefaultSchemaTableNameOrOptions extends keyof (DefaultSchema["Tables"] &
        DefaultSchema["Views"])
    ? (DefaultSchema["Tables"] &
        DefaultSchema["Views"])[DefaultSchemaTableNameOrOptions] extends {
        Row: infer R
      }
      ? R
      : never
    : never

export type TablesInsert<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Insert: infer I
    }
    ? I
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Insert: infer I
      }
      ? I
      : never
    : never

export type TablesUpdate<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Update: infer U
    }
    ? U
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Update: infer U
      }
      ? U
      : never
    : never

export type Enums<
  DefaultSchemaEnumNameOrOptions extends
    | keyof DefaultSchema["Enums"]
    | { schema: keyof DatabaseWithoutInternals },
  EnumName extends (DefaultSchemaEnumNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"]
    : never) = never,
> = DefaultSchemaEnumNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"][EnumName]
  : DefaultSchemaEnumNameOrOptions extends keyof DefaultSchema["Enums"]
    ? DefaultSchema["Enums"][DefaultSchemaEnumNameOrOptions]
    : never

export type CompositeTypes<
  PublicCompositeTypeNameOrOptions extends
    | keyof DefaultSchema["CompositeTypes"]
    | { schema: keyof DatabaseWithoutInternals },
  CompositeTypeName extends (PublicCompositeTypeNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"]
    : never) = never,
> = PublicCompositeTypeNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"][CompositeTypeName]
  : PublicCompositeTypeNameOrOptions extends keyof DefaultSchema["CompositeTypes"]
    ? DefaultSchema["CompositeTypes"][PublicCompositeTypeNameOrOptions]
    : never

export const Constants = {
  graphql_public: {
    Enums: {},
  },
  public: {
    Enums: {
      book_status: ["draft", "published"],
      chapter_access: ["free", "locked"],
      duration_source: ["detected", "manual"],
      maturity: ["general", "mature_17"],
    },
  },
} as const
