//
//  BackgroundServiceAction.swift
//  foreground_task_everywhere
//
//  Created by WOO JIN HWANG on 2021/08/11.
//

import Foundation

enum BackgroundServiceAction: String {
  case API_START
  case API_RESTART
  case API_UPDATE
  case API_STOP
  
  case APP_TERMINATE

  /// iOS woke the app for a background refresh after ending it while the
  /// service ran. Never stored.
  case SYSTEM_REFRESH
}
