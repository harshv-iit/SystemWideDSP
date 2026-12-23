package com.harshviit.systemwidedsp

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import com.harshviit.systemwidedsp.ui.SystemWideDSPApp
import com.harshviit.systemwidedsp.ui.theme.SystemWideDSPGlassTheme

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent {
            SystemWideDSPGlassTheme {
                SystemWideDSPApp()
            }
        }
    }
}
