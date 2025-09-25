#!/bin/bash

# Alberta Political Blog - Auto Project Generator
echo "🍁 Creating Alberta Political Blog project..."

# Create directory structure
mkdir -p alberta-political-blog/{templates,static/{css,uploads},posts,assets/images}
cd alberta-political-blog

# Create server.py
cat > server.py << 'EOF'
from flask import Flask, render_template, request, redirect, url_for, flash, session, abort, jsonify
import os
from werkzeug.utils import secure_filename
from datetime import datetime
from bs4 import BeautifulSoup
import bleach
import logging
import re
from dotenv import load_dotenv

# Load environment variables
load_dotenv()

# Set up logging
log_level = logging.INFO if os.getenv('FLASK_ENV') == 'production' else logging.DEBUG
logging.basicConfig(
    level=log_level,
    format='%(asctime)s - %(name)s - %(levelname)s - %(message)s'
)
logger = logging.getLogger(__name__)

app = Flask(__name__)

# Generate a secure secret key if not provided
secret_key = os.getenv('FLASK_SECRET_KEY')
if not secret_key:
    secret_key = os.urandom(24).hex()
    logger.warning("No FLASK_SECRET_KEY provided, using generated key")

app.secret_key = secret_key

# Configuration
POSTS_DIR = os.getenv('POSTS_DIR', 'posts')
UPLOAD_FOLDER = os.getenv('UPLOAD_FOLDER', 'static/uploads')
ADMIN_USERNAME = os.getenv('ADMIN_USERNAME', 'admin')
ADMIN_PASSWORD = os.getenv('ADMIN_PASSWORD')

if not ADMIN_PASSWORD:
    logger.error("ADMIN_PASSWORD environment variable not set!")
    raise ValueError("ADMIN_PASSWORD must be set for production deployment")

ALLOWED_EXTENSIONS = {'png', 'jpg', 'jpeg', 'gif', 'mp4', 'webm', 'mp3', 'wav'}
MAX_FILE_SIZE = int(os.getenv('MAX_CONTENT_LENGTH', 50 * 1024 * 1024))  # 50MB default

app.config['UPLOAD_FOLDER'] = UPLOAD_FOLDER
app.config['MAX_CONTENT_LENGTH'] = MAX_FILE_SIZE

# Ensure directories exist
os.makedirs(UPLOAD_FOLDER, exist_ok=True)
os.makedirs(POSTS_DIR, exist_ok=True)

def allowed_file(filename):
    """Check if file extension is allowed."""
    return '.' in filename and filename.rsplit('.', 1)[1].lower() in ALLOWED_EXTENSIONS

def get_file_size_mb(filepath):
    """Get file size in MB."""
    return os.path.getsize(filepath) / (1024 * 1024)

def sanitize_content(content):
    """Sanitize HTML content with enhanced security."""
    if not content:
        return ""
    
    # Allowed HTML tags and attributes
    allowed_tags = [
        'p', 'br', 'strong', 'b', 'em', 'i', 'u', 's', 'strike',
        'ul', 'ol', 'li', 'a', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6',
        'blockquote', 'code', 'pre', 'span', 'div'
    ]
    
    allowed_attributes = {
        'a': ['href', 'title', 'target', 'rel'],
        'span': ['style'],
        'div': ['style'],
        '*': ['class']
    }
    
    # Clean the HTML
    cleaned = bleach.clean(
        content,
        tags=allowed_tags,
        attributes=allowed_attributes,
        protocols=['http', 'https', 'mailto'],
        strip=True
    )
    
    return cleaned

def create_post_snippet(content, max_length=150):
    """Create a clean snippet from post content."""
    if not content:
        return ""
    
    # Parse HTML and extract text
    soup = BeautifulSoup(content, 'html.parser')
    text = soup.get_text().strip()
    
    # Create snippet
    if len(text) <= max_length:
        return text
    else:
        # Find the last space within the limit
        snippet = text[:max_length]
        last_space = snippet.rfind(' ')
        if last_space > max_length * 0.8:  # Only cut at space if it's not too early
            snippet = snippet[:last_space]
        return snippet + '...'

def get_post_metadata(post_filename):
    """Get metadata for a post."""
    metadata = {}
    meta_file = f'{POSTS_DIR}/{post_filename}.meta'
    
    if os.path.exists(meta_file):
        try:
            with open(meta_file, 'r', encoding='utf-8') as f:
                for line in f.read().strip().split('\n'):
                    if ':' in line:
                        key, value = line.split(':', 1)
                        metadata[key.strip()] = value.strip()
        except Exception as e:
            logger.error(f"Error reading metadata file {meta_file}: {e}")
    
    return metadata

def save_post_metadata(post_filename, thumbnail=None, video=None, audio=None):
    """Save metadata for a post."""
    meta_file = f'{POSTS_DIR}/{post_filename}.meta'
    meta_content = []
    
    if thumbnail:
        meta_content.append(f"thumbnail:{thumbnail}")
    if video:
        meta_content.append(f"video:{video}")
    if audio:
        meta_content.append(f"audio:{audio}")
    
    if meta_content:
        try:
            with open(meta_file, 'w', encoding='utf-8') as f:
                f.write('\n'.join(meta_content))
            logger.debug(f"Saved metadata to {meta_file}")
        except Exception as e:
            logger.error(f"Error saving metadata to {meta_file}: {e}")

# Error handlers
@app.errorhandler(403)
def forbidden(e):
    flash("Access denied: Please log in as admin.", "error")
    return redirect(url_for('login_page'))

@app.errorhandler(404)
def not_found(e):
    return render_template('404.html'), 404

@app.errorhandler(413)
def too_large(e):
    flash("File too large. Maximum file size is 50MB.", "error")
    return redirect(request.url)

# Routes
@app.route('/')
def home():
    """Homepage with latest posts."""
    posts = []
    
    try:
        if not os.path.exists(POSTS_DIR):
            logger.warning(f"Posts directory {POSTS_DIR} does not exist")
            return render_template('index.html', posts=posts)
        
        # Get all HTML files in posts directory
        post_files = []
        for filename in os.listdir(POSTS_DIR):
            if filename.endswith('.html') and not filename.endswith('.meta'):
                post_path = os.path.join(POSTS_DIR, filename)
                mod_time = os.path.getmtime(post_path)
                post_files.append((filename, mod_time))
        
        # Sort by modification time (newest first)
        post_files.sort(key=lambda x: x[1], reverse=True)
        
        # Process each post
        for filename, mod_time in post_files:
            try:
                post_name = filename.replace('.html', '')
                logger.debug(f"Processing post: {post_name}")
                
                # Read post content
                with open(f'{POSTS_DIR}/{filename}', 'r', encoding='utf-8') as f:
                    content = f.read()
                
                # Create snippet
                snippet = create_post_snippet(content)
                
                # Get metadata
                metadata = get_post_metadata(filename)
                
                # Format date
                formatted_date = datetime.fromtimestamp(mod_time).strftime("%B %d, %Y at %I:%M %p")
                
                posts.append({
                    'name': post_name,
                    'snippet': snippet,
                    'thumbnail': metadata.get('thumbnail'),
                    'video': metadata.get('video'),
                    'audio': metadata.get('audio'),
                    'date': formatted_date,
                    'timestamp': mod_time
                })
                
            except Exception as e:
                logger.error(f"Error processing post {filename}: {e}")
                continue
                
    except PermissionError as e:
        logger.error(f"PermissionError in home route: {e}")
        abort(403)
    except Exception as e:
        logger.error(f"Error in home route: {e}")
        flash("Error loading posts. Please try again later.", "error")
    
    return render_template('index.html', posts=posts)

@app.route('/posts')
def posts_list():
    """List all posts page."""
    # For now, redirect to home. In a full implementation, this would show a paginated list
    return redirect(url_for('home'))

@app.route('/post/<post_name>')
def post(post_name):
    """Display individual post."""
    try:
        post_file = f'{POSTS_DIR}/{post_name}.html'
        
        if not os.path.exists(post_file):
            logger.warning(f"Post not found: {post_name}")
            flash("Post not found.", "error")
            return redirect(url_for('home'))
        
        logger.debug(f"Accessing post: {post_name}")
        
        # Read post content
        with open(post_file, 'r', encoding='utf-8') as f:
            content = f.read()
        
        # Parse content to extract title
        soup = BeautifulSoup(content, 'html.parser')
        title_element = soup.find('h1')
        title = title_element.get_text() if title_element else post_name.replace('_', ' ').title()
        
        # Remove title from content to avoid duplication
        if title_element:
            title_element.decompose()
        
        content_html = str(soup)
        
        # Get metadata
        metadata = get_post_metadata(f'{post_name}.html')
        
        # Get post date
        mod_time = os.path.getmtime(post_file)
        formatted_date = datetime.fromtimestamp(mod_time).strftime("%B %d, %Y at %I:%M %p")
        
        return render_template('post_display.html', 
                             title=title, 
                             content=content_html, 
                             thumbnail=metadata.get('thumbnail'),
                             video=metadata.get('video'),
                             audio=metadata.get('audio'),
                             date=formatted_date)
        
    except PermissionError:
        logger.error(f"Permission denied accessing post: {post_name}")
        abort(403)
    except Exception as e:
        logger.error(f"Error displaying post {post_name}: {e}")
        flash("Error loading post. Please try again.", "error")
        return redirect(url_for('home'))

@app.route('/projects')
def project():
    """Project page."""
    return render_template('project.html')

@app.route('/about.html')
def about():
    """About page (redirect to project for now)."""
    return redirect(url_for('project'))

@app.route('/login')
def login_page():
    """Login page."""
    return render_template('login.html')

@app.route('/login', methods=['POST'])
def login():
    """Handle login form submission."""
    try:
        username = request.form.get('username', '').strip()
        password = request.form.get('password', '')
        
        if not username or not password:
            flash("Please enter both username and password.", "error")
            return redirect(url_for('login_page'))
        
        if username == ADMIN_USERNAME and password == ADMIN_PASSWORD:
            session['logged_in'] = True
            session['username'] = username
            flash("Welcome back! You're now logged in.", "success")
            return redirect(url_for('new_post_page'))
        else:
            flash("Invalid credentials. Please try again.", "error")
            return redirect(url_for('login_page'))
            
    except Exception as e:
        logger.error(f"Error during login: {e}")
        flash("Login error. Please try again.", "error")
        return redirect(url_for('login_page'))

@app.route('/logout')
def logout():
    """Handle logout."""
    session.pop('logged_in', None)
    session.pop('username', None)
    flash("You have been logged out successfully.", "success")
    return redirect(url_for('home'))

@app.route('/new_post')
def new_post_page():
    """New post creation page."""
    if not session.get('logged_in'):
        flash("Please log in to create a post.", "error")
        return redirect(url_for('login_page'))
    return render_template('new_post.html')

@app.route('/new_post', methods=['POST'])
def new_post():
    """Handle new post creation."""
    if not session.get('logged_in'):
        logger.warning("Unauthorized post creation attempt")
        abort(403)
    
    try:
        # Get form data
        title = request.form.get('title', '').strip()
        content = request.form.get('body', '').strip() or request.form.get('body_fallback', '').strip()
        
        # Validate input
        if not title:
            flash("Post title is required.", "error")
            return redirect(url_for('new_post_page'))
        
        if not content or content in ['<p><br></p>', '<p></p>', '']:
            flash("Post content cannot be empty.", "error")
            return redirect(url_for('new_post_page'))
        
        # Sanitize content
        clean_content = sanitize_content(content)
        if not clean_content:
            flash("Content was removed during sanitization. Please check your formatting.", "error")
            return redirect(url_for('new_post_page'))
        
        # Create secure filename
        safe_title = re.sub(r'[^\w\s-]', '', title)  # Remove special chars
        safe_title = re.sub(r'[-\s]+', '_', safe_title)  # Replace spaces/hyphens with underscores
        filename = secure_filename(safe_title) + '.html'
        
        if not filename or filename == '.html':
            filename = f"post_{datetime.now().strftime('%Y%m%d_%H%M%S')}.html"
        
        # Handle file uploads
        uploaded_files = {}
        
        for file_type in ['thumbnail', 'video', 'audio']:
            file_obj = request.files.get(file_type)
            if file_obj and file_obj.filename and allowed_file(file_obj.filename):
                try:
                    # Create secure filename for upload
                    original_filename = secure_filename(file_obj.filename)
                    timestamp = datetime.now().strftime('%Y%m%d_%H%M%S')
                    upload_filename = f"{timestamp}_{original_filename}"
                    upload_path = os.path.join(app.config['UPLOAD_FOLDER'], upload_filename)
                    
                    # Save file
                    file_obj.save(upload_path)
                    
                    # Check file size
                    if get_file_size_mb(upload_path) > 50:
                        os.remove(upload_path)  # Remove oversized file
                        flash(f"{file_type.title()} file is too large (max 50MB).", "error")
                        continue
                    
                    uploaded_files[file_type] = upload_filename
                    logger.info(f"Saved {file_type}: {upload_filename}")
                    
                except Exception as e:
                    logger.error(f"Error uploading {file_type}: {e}")
                    flash(f"Error uploading {file_type} file.", "error")
        
        # Save post content
        post_path = f'{POSTS_DIR}/{filename}'
        with open(post_path, 'w', encoding='utf-8') as f:
            f.write(f"<h1>{title}</h1>\n{clean_content}")
        
        # Save metadata
        save_post_metadata(filename, 
                          uploaded_files.get('thumbnail'),
                          uploaded_files.get('video'),
                          uploaded_files.get('audio'))
        
        logger.info(f"Created new post: {filename}")
        flash("Post created successfully!", "success")
        return redirect(url_for('post', post_name=filename.replace('.html', '')))
        
    except PermissionError as e:
        logger.error(f"PermissionError creating post: {e}")
        flash("Permission error. Unable to save post.", "error")
        return redirect(url_for('new_post_page'))
    except Exception as e:
        logger.error(f"Error creating post: {e}")
        flash("Error creating post. Please try again.", "error")
        return redirect(url_for('new_post_page'))

# API endpoints for potential future use
@app.route('/api/posts')
def api_posts():
    """API endpoint to get posts as JSON."""
    try:
        posts = []
        if os.path.exists(POSTS_DIR):
            for filename in os.listdir(POSTS_DIR):
                if filename.endswith('.html'):
                    post_name = filename.replace('.html', '')
                    post_path = os.path.join(POSTS_DIR, filename)
                    mod_time = os.path.getmtime(post_path)
                    
                    with open(post_path, 'r', encoding='utf-8') as f:
                        content = f.read()
                    
                    metadata = get_post_metadata(filename)
                    
                    posts.append({
                        'name': post_name,
                        'snippet': create_post_snippet(content),
                        'date': datetime.fromtimestamp(mod_time).isoformat(),
                        'thumbnail': metadata.get('thumbnail'),
                        'video': metadata.get('video'),
                        'audio': metadata.get('audio')
                    })
        
        # Sort by date (newest first)
        posts.sort(key=lambda x: x['date'], reverse=True)
        return jsonify(posts)
        
    except Exception as e:
        logger.error(f"API error: {e}")
        return jsonify({'error': 'Internal server error'}), 500

@app.route('/health')
def health_check():
    """Health check endpoint."""
    return jsonify({
        'status': 'healthy',
        'timestamp': datetime.now().isoformat(),
        'posts_count': len([f for f in os.listdir(POSTS_DIR) if f.endswith('.html')]) if os.path.exists(POSTS_DIR) else 0
    })

# Template filters
@app.template_filter('truncate_words')
def truncate_words_filter(text, length=20):
    """Truncate text to specified number of words."""
    words = text.split()
    if len(words) <= length:
        return text
    return ' '.join(words[:length]) + '...'

@app.template_filter('format_date')
def format_date_filter(timestamp):
    """Format timestamp to readable date."""
    return datetime.fromtimestamp(timestamp).strftime("%B %d, %Y")

# Context processors
@app.context_processor
def utility_processor():
    """Add utility functions to template context."""
    return dict(
        now=datetime.now(),
        len=len,
        enumerate=enumerate
    )

if __name__ == '__main__':
    # Development server configuration
    debug_mode = os.getenv('FLASK_DEBUG', 'False').lower() == 'true'
    port = int(os.getenv('PORT', 5000))
    host = os.getenv('HOST', '0.0.0.0')
    
    logger.info(f"Starting Alberta Political Blog server on {host}:{port} (debug={debug_mode})")
    
    app.run(
        host=host,
        port=port,
        debug=debug_mode,
        threaded=True
    )
EOF

echo "✅ Created server.py"

# Create requirements.txt
cat > requirements.txt << 'EOF'
Flask==3.0.0
Werkzeug==3.0.1
beautifulsoup4==4.12.2
bleach==6.1.0
gunicorn==21.2.0
python-dotenv==1.0.0
Pillow==10.1.0
EOF

echo "✅ Created requirements.txt"

# Create Dockerfile
cat > Dockerfile << 'EOF'
# Use Python 3.11 slim image
FROM python:3.11-slim

# Set working directory
WORKDIR /app

# Install system dependencies
RUN apt-get update && apt-get install -y \
    gcc \
    && rm -rf /var/lib/apt/lists/*

# Copy requirements first for better caching
COPY requirements.txt .

# Install Python dependencies
RUN pip install --no-cache-dir -r requirements.txt

# Copy application code
COPY . .

# Create necessary directories
RUN mkdir -p posts static/uploads

# Set environment variables
ENV FLASK_APP=server.py
ENV FLASK_ENV=production
ENV PYTHONPATH=/app

# Create non-root user for security
RUN useradd --create-home --shell /bin/bash app && \
    chown -R app:app /app
USER app

# Expose port
EXPOSE 10000

# Health check
HEALTHCHECK --interval=30s --timeout=30s --start-period=5s --retries=3 \
  CMD curl -f http://localhost:10000/health || exit 1

# Run the application
CMD ["gunicorn", "--bind", "0.0.0.0:10000", "--workers", "2", "--threads", "2", "--timeout", "120", "server:app"]
EOF

echo "✅ Created Dockerfile"

echo "🍁 Alberta Political Blog project created!"
echo "📁 Directory: $(pwd)"
echo ""
echo "Next steps:"
echo "1. Add Alberta assets to assets/images/"
echo "2. Copy remaining files (templates, static/css)"
echo "3. Initialize git and push to repository"
echo "4. Deploy to Render.com"
EOF

chmod +x create_alberta_blog.sh